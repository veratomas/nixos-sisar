# SISAR — configuración NixOS del cluster

## Hosts

| Host | Perfil | Rol |
|---|---|---|
| `sisar-server` | `profiles/server.nix` | disco central y NFS, PostgreSQL, API, registry e imágenes, bot, página (ISAT + nginx + Cloudflare Tunnel) |
| `sisar1`–`sisar4` | `profiles/compute.nix` | scheduler, disco de datos propio para jobs/ (`sisar1` además guarda los respaldos) |

Todos son headless: se entra por SSH. Ningún host trae herramientas de
desarrollo; salen del `nix develop` de cada repo (en este, colmena y Claude
Code; en `sisar`, Rust, sqlx, Python y los tests).

## Qué es de esta instalación

Cuatro archivos de datos en la raíz, y nada más:

| Archivo | Qué tiene |
|---|---|
| `site.nix` | dominio, túnel, LAN (gateway, DNS, placa), zona horaria, bot de Telegram, URL de los KMZ |
| `nodes.nix` | los hosts y sus IP |
| `developers.nix` | las personas: cuenta, uid, clave, admin |
| `sisar-cluster.nix` | lo de SISAR que vale para toda la flota (base, registry, tiers, workflows) |

Más el `hosts/<host>/hardware-configuration.nix` de cada máquina
(`nixos-generate-config --show-hardware-config`). Un host nuevo de cómputo es
una línea en `nodes.nix` y un `hosts/<host>/default.nix` con su hardware, su
cargador de arranque y `services.sisar.scheduler.resources`.

## Desplegar

Ver `CONTRIBUTING.md`. En corto, con tu clave autorizada en `developers.nix`:

```
nix develop -c sisar-deploy                       # server, imágenes, después los nodos
nix develop -c colmena apply --on sisar-server    # un host
nix develop -c colmena apply build                # evaluar y compilar, sin activar
```

## Almacenamiento

Hay **dos** árboles, y la diferencia importa:

### 1. El árbol central, en `sisar-server`

NFSv4, raíz del export en `/srv/sisar` (`fsid=0`), montado en el mismo path en
los seis hosts (`modules/nfs-server.nix`, `modules/nfs-client.nix`):

```
/srv/sisar/archive    material reutilizable: SLC, DEM, órbitas, weather
/srv/sisar/logs       salida de los contenedores
/srv/sisar/results    lo exportado de cada job terminado — lo que sirve la API
```

### 2. Los jobs, locales a cada nodo

Cada nodo de cómputo guarda sus jobs en su **propio disco** y los publica con un
nombre que es idéntico en todos los hosts (`modules/storage-nodes.nix`):

```
/srv/sisar-nodes/<nodo>/jobs/<uuid>

    <nodo> == el host    -> bind mount de /var/lib/sisar/jobs (local)
    <nodo> != el host    -> NFSv4 contra el export de ese nodo
```

El bind mount del propio directorio no es redundante: es lo que hace que el
dueño llame a sus jobs igual que sus peers. `job_spec.toml` y los bind-mounts de
Docker guardan rutas absolutas, y el scheduler prefiere las tareas cuyo
`work_dir` empieza con su propio root, así que un directorio con dos nombres
rompe las dos cosas. (El módulo anterior, `nfs-jobs-p2p.nix`, tenía justamente
ese problema: `/srv/<host>/jobs` para el dueño y `/mnt/peers/<host>/jobs` para
los demás.)

Los nodos todavía no tienen disco de datos propio: `/var/lib/sisar/jobs` está
hoy en el disco de sistema. Cuando lo tengan, alcanza con montarlo ahí; el
módulo no cambia.

Los clientes usan `x-systemd.automount` para lo remoto: el montaje ocurre al
primer acceso y el arranque no se bloquea si el otro host no está levantado. El
bind local, en cambio, se monta siempre — el scheduler lo necesita desde el
arranque, y fallar es mejor que escribir bajo un mountpoint vacío.

Los UID/GID están fijados a mano (`sisar`=1000, `tvera`=1001, `bpalazzo`=1002,
grupo compartido `sisar-data`=3000) porque NFS mapea por número: si difieren
entre hosts, los permisos se rompen.

Comprobaciones útiles:

```
# en sisar-server
sudo exportfs -v
systemctl status nfs-server

# en un cliente
showmount -e sisar-server
ls /srv/sisar
```

## SSH

`modules/ssh.nix`, todo derivado de `developers.nix`: cada persona entra con su
cuenta y su clave; los admins además como root (así despliega colmena, y el
journal de sshd registra qué clave fue). Root nunca por contraseña.

## Red — "Temporary failure in name resolution"

Los valores de `gateway`, `nameservers` e `iface` en `modules/hosts-lan.nix`
son los que hay que verificar contra la red real: las IPs de los hosts pueden
estar bien y aun así no haber internet si el gateway está mal, porque sin ruta
por defecto tampoco se llega al servidor DNS.

Para separar los síntomas, en el host afectado:

```
ip -br addr                 # ¿tomó la IP?
ip route | grep default     # ¿hay ruta por defecto?
ping -c1 192.168.0.1        # ¿responde el gateway?
ping -c1 8.8.8.8            # ¿sale a internet? (routing)
cat /etc/resolv.conf        # ¿hay nameserver?
ping -c1 google.com         # (DNS)
```

Interpretación:

| Resultado                                  | Causa                                  |
|--------------------------------------------|----------------------------------------|
| No hay ruta por defecto                    | `gateway` mal, o el perfil no se aplicó |
| El gateway no responde al ping             | `gateway` es de otra red                |
| `8.8.8.8` anda pero `google.com` no        | sólo DNS: revisar `nameservers`         |
| `resolv.conf` vacío                        | NetworkManager no aplicó `dns`          |

El gateway y el DNS correctos se sacan de un equipo que ya funcione en esa
misma red: `ip route | grep default` y `cat /etc/resolv.conf`. En la red
`icediac` ambos son **192.168.0.240** (no `.1`).

Ojo con el rango: las IPs estáticas `.241`–`.245` tienen que quedar FUERA del
pool de DHCP del router, o tarde o temprano el DHCP le entrega una de esas
direcciones a otro equipo y se produce un conflicto difícil de diagnosticar.

Estado del perfil, en el host:

```
nmcli con show lan
nmcli device show enp3s0
```

Si `nmcli con show` no lista `lan`, el keyfile no se aplicó; si lo lista pero
el dispositivo no lo usa, revisá que `interface-name` coincida con `ip -br link`.

## Colmena — problemas frecuentes

**`nixpkgs.overlays` / `nixpkgs.config` en módulos.** Colmena pasa
`meta.nixpkgs` a cada nodo como `nixpkgs.pkgs`, y el módulo nixpkgs de NixOS
prohíbe combinarlo con `nixpkgs.overlays` o `nixpkgs.config`. El síntoma es una
assertion del estilo *"Your system configures nixpkgs with an externally
created instance"*, o bien `attribute 'rust-bin' missing` / `attribute
'unstable' missing` si el overlay se descartó en silencio. Por eso ambos
overlays y `allowUnfree` viven en `flake.nix` y no en módulos, y por eso se
eliminó `modules/unstable.nix`.

**Permission denied (publickey,password).** Colmena corre SSH sin interacción:
`PasswordAuthentication` no le sirve. El usuario con el que se conecta
(`deployment.targetUser` en `flake.nix`, hoy `root`) tiene que tener autorizada
la clave — y tienen que ser EL MISMO usuario en los dos lados. El error
aparece, típicamente, cuando la clave está autorizada para un usuario y
`targetUser` apunta a otro.

Fuente única: `deployKeys` en `flake.nix`, que `modules/ssh.nix` autoriza para
root. Probá a mano antes de culpar a colmena:

```
ssh -o BatchMode=yes root@192.168.0.242 true
```

Tiene que salir sin pedir nada. Si falla:

```
ssh -v root@192.168.0.242 true 2>&1 | grep -i "offering\|authentications"
```

**Huevo y gallina.** La clave llega a un host recién cuando ESE host aplica la
configuración. En el bootstrap hay que hacer `sudo nixos-rebuild switch` local
(o por SSH con contraseña) en cada máquina una vez; a partir de ahí colmena
puede empujar sola.

**No corras colmena con `sudo`.** Con sudo, SSH usa `/root/.ssh` de tu equipo
local en vez de tu `~/.ssh`, y no encuentra la clave privada. Colmena escala
privilegios en el destino, no en el origen.

**Archivos nuevos que "no existen".** Nix ignora lo que no esté en el índice de
git. Si agregaste un módulo y falla con *path does not exist*, faltó
`git add modules/<archivo>.nix`.

**`colmena: command not found`.** Colmena es un binario externo, no un módulo
de NixOS: no lo instala la config de los hosts. Opciones, de menos a más
permanente:

```
# 1. Una sola vez, sin instalar nada (ojo con el `--`)
nix run nixpkgs#colmena -- apply switch --on @client

# 2. Entrar al devShell del repo (versión fijada por flake.lock)
nix develop
colmena apply switch --on @client
```

Para dejarlo instalado en tu equipo de trabajo, agregá `colmena` a
`environment.systemPackages` de esa máquina. Si el equipo desde el que
desplegás no es NixOS, `nix run` funciona igual mientras tenga nix con flakes
habilitado (`experimental-features = nix-command flakes` en `nix.conf`).

**`cannot update unlocked flake input 'hive' in pure mode`.** Colmena evalúa
los flakes con `nix eval` y para eso necesita la salida `colmenaHive`, generada
con `colmena.lib.makeHive`. Sin ella cae al evaluador viejo
(`nix-instantiate` + `builtins.getFlake`), que no funciona en modo puro con
Nix 2.21+. El flake ya declara el input `colmena` y expone `colmenaHive`; si
venís de una versión anterior del repo, hace falta:

```
nix flake lock   # para agregar el input nuevo
```

Y usar la colmena del input (la del devShell), no cualquiera del sistema: la
de nixpkgs puede ser 0.4.0, que todavía usa el evaluador viejo. Detalles en
https://github.com/zhaofengli/colmena/issues/259

**Diagnóstico.** Separá evaluación de despliegue: `colmena apply build` compila
sin tocar las máquinas, y `--show-trace` da el error completo.

```
nix run nixpkgs#colmena -- apply build --on sisar1 --show-trace
nix run nixpkgs#colmena -- apply switch --on @client -v
nix run nixpkgs#colmena -- apply switch --on sisar-server
```

Si `nixos-rebuild build --flake .#sisar1` funciona y `colmena apply build` no,
el problema está en la capa de colmena (los dos puntos de arriba), no en la
configuración del host.

## El código de SISAR viene del flake de SISAR

Los módulos `services.sisar.server` y `services.sisar.scheduler` ya no viven acá:
están en el repositorio `sisar`, al lado de los structs de configuración que
generan. Este repositorio los consume como input.

Mientras estuvieron separados nadie podía probar el par, y derivaron: el módulo
emitía `server.listen` mientras `ServerConfig` leía `host` y `port`, serde
ignoraba la clave desconocida y el servidor escuchaba en `127.0.0.1` sin un solo
error. El flake de SISAR ahora trae un check que le pasa el TOML generado a los
binarios con `--check-config`.

El input es `git+ssh` y no `github:`, a propósito: el repositorio es privado, y
el fetcher `github:` resuelve por la API REST de GitHub, que desde Nix va sin
credenciales. Un repositorio privado le devuelve **404**, que es indistinguible
de uno que no existe:

```
error: unable to download 'https://api.github.com/repos/veratomas/sisar/commits/HEAD':
       HTTP error 404
```

Con `git+ssh` usa git, que ya tiene la clave con la que empujás. Hace falta
tener el agente SSH disponible: `colmena` evalúa en esta máquina y como tu
usuario, así que alcanza. `sudo nixos-rebuild` no vería el agente.

Para trabajar contra una copia local sin empujar:

```bash
nix eval .#nixosConfigurations.sisar1.config.system.build.toplevel.drvPath \
  --override-input sisar /ruta/al/repo/sisar
```

No commitear el lock generado con `--override-input`: queda con una URL
`file:///` de esta máquina.

## Dónde se configura la flota

`sisar-cluster.nix` en la raíz: un archivo de datos, no un módulo. Tiene lo que
vale para todos — base de datos, raíz central, credenciales, etiquetas de
imagen, `userTiers` (sólo el servidor) y el contenido de `workflows.toml` (tiers y overrides por
etapa).

Lo consumen los dos módulos envoltorio:

| Módulo | Para | Trae del flake |
|---|---|---|
| `modules/sisar-node.nix` | los nodos de cómputo | `nixosModules.scheduler` |
| `modules/sisar-master.nix` | `sisar-server` | `nixosModules.server` |

Un host de cómputo queda en esto (ver `hosts/sisar2/default.nix`):

```nix
imports = [ ./hardware-configuration.nix ../../profiles/compute.nix ];
services.sisar.scheduler.resources = { cpuCores = 8; ramGb = 16.0; };
```

Todo se aplica con `mkDefault`, así que un nodo puede apartarse cuando hace
falta — otro disco, otro `storage.minFreeGb` — sin perder el lugar único donde
está el valor común. Los límites por tier (`userTiers`) los aplica sólo el
servidor.

Qué tier le toca a cada etapa **no** está acá: está compilado en
`shared/src/models.rs` (`resource_tier()`). Acá se define cuánto cuesta cada
tier, y `isce2_overrides` / `mintpy_overrides` / `miaplpy_overrides` escapan del
tier para una etapa puntual.
