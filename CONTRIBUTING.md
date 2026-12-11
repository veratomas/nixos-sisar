# Cómo trabajar en el cluster

## Tu cuenta

Cada persona tiene su cuenta en los seis hosts, declarada en
[`developers.nix`](developers.nix) con su uid y su clave SSH pública. Para
sumar a alguien: una entrada nueva ahí y un deploy. `admin = true` da wheel,
docker, la consola `sisar-tui` y root por SSH (para desplegar).

`sisar` es la cuenta de los servicios (scheduler, API, uid 1000 del NFS). No
se entra ni se trabaja con ella.

## Código

Cada uno clona en su propio home, con su clave y su identidad de git:

```sh
git config --global user.name  "Nombre Apellido"
git config --global user.email "tu@mail"
git clone git@github.com:veratomas/nixos-sisar ~/nixos-sisar
git clone git@github.com:veratomas/sisar ~/sisar   # rama 0.5.0
```

Tu cuenta de GitHub tiene que tener acceso a `veratomas/sisar`,
`veratomas/nixos-sisar` y `NicoLanzarini/isat`: el flake baja los dos últimos
con tu clave al evaluar.

## Desplegar (admins)

```sh
cd ~/nixos-sisar
nix develop -c sisar-deploy        # server, imágenes y después los nodos
nix develop -c colmena apply --on sisar-server   # un solo host
```

colmena entra como root con tu clave; el journal de sshd registra cuál fue.

## Secretos

Nunca en un repo ni en el store. Viven en `/etc/sisar/` (root, 0600/0640) y
los módulos sólo los referencian por ruta: `bot.env`,
`interface-tokens.toml`, `netrc`, `cdsapirc`, `pgpass`, `cloudflared/`.
