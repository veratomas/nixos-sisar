# sisar-cluster.nix — lo que vale para TODA la flota, en un solo lugar.
#
# Datos, no un módulo: lo leen tanto modules/sisar-node.nix (los schedulers)
# como modules/sisar-master.nix (el API server). Ese es el punto — el registry
# de las imágenes tiene que coincidir entre el servidor y los nodos, y hasta
# ahora eran dos declaraciones separadas con un comentario pidiendo que no
# divergieran. Acá es una sola. `userTiers` lo lee solo el servidor.
#
# Para cambiar algo de toda la flota se toca este archivo y se despliega. Lo que
# es genuinamente por nodo — `resources`, y `storage.minFreeGb` si ese nodo
# tiene otro disco — vive en hosts/<nodo>/default.nix.
{
  # Dirección de la base. Sin contraseña: va en ~/.pgpass del usuario sisar.
  databaseUrl = "postgres://sisar@sisar-server/sisar";

  centralRoot = "/srv/sisar";

  # Credenciales, fuera del store, root:sisar-data 0640 en cada nodo.
  netrcFile = "/etc/sisar/netrc";
  cdsapircFile = "/etc/sisar/cdsapirc";

  # El registry de las imágenes, en sisar-server. Las seis referencias, con
  # el tag del commit de `sisar` que fija flake.lock, las arma el módulo
  # services.sisar.images (en el repo sisar): acá sólo va dónde está.
  # Una IP y no "sisar-server": en el propio servidor ese nombre resuelve a
  # 127.0.0.2, y la referencia tiene que ser el mismo string en todos lados.
  registry = "${(import ./nodes.nix).server.sisar-server}:5000";

  # Lo que vigila y puede reiniciar la consola de administración (sisar-tui),
  # por rol de host. Una sola lista para las dos puntas: modules/sisar-master.nix
  # arma con ella los hosts de la consola, y modules/sisar-admins.nix la regla
  # de polkit que deja a sisar-admins hacer `systemctl restart` SÓLO de las
  # unidades con `restart = "systemctl"`. sisar-scheduler se reinicia por la
  # base (drena y sale), no por systemctl.
  #
  # postgresql y nfs-server quedan sin reinicio a propósito: reiniciarlos desde
  # una consola deja colgados a todos los nodos.
  adminUnits = {
    server = [
      { name = "sisar-server"; restart = "systemctl"; }
      { name = "postgresql"; }
      { name = "nginx"; restart = "systemctl"; }
      { name = "nfs-server"; }
      { name = "docker-registry"; }
      { name = "sisar-images-build"; restart = "systemctl"; }
      { name = "sisar-bot"; restart = "systemctl"; }
    ];
    compute = [
      { name = "sisar-scheduler"; restart = "scheduler"; }
      { name = "docker"; restart = "systemctl"; }
      { name = "sisar-images-pull"; restart = "systemctl"; }
    ];
  };

  # Límites por tier de usuario. El servidor los aplica al aceptar el job; el
  # scheduler usa max_concurrent_jobs al despachar. TIENEN que coincidir, y por
  # eso se declaran una sola vez. `workflows` es qué técnicas puede pedir cada
  # tier (lo aplica el servidor; el scheduler solo acepta la clave): psi
  # (MiaplPy) es la más cara, solo para pro; ifgram (un par) para todos.
  userTiers = {
    demo = {
      max_aoi_km2 = 500;
      max_time_range_days = 0;
      max_concurrent_jobs = 1;
      max_jobs_per_month = 3;
      workflows = [ "dinsar" "sbas" "ifgram" ];
    };
    free = {
      max_aoi_km2 = 2000;
      max_time_range_days = 0;
      max_concurrent_jobs = 2;
      max_jobs_per_month = 10;
      workflows = [ "dinsar" "sbas" "ifgram" ];
    };
    pro = {
      max_aoi_km2 = 0;
      max_time_range_days = 0;
      max_concurrent_jobs = 5;
      max_jobs_per_month = 0;
      workflows = [ "dinsar" "sbas" "psi" "ifgram" ];
    };
  };

  # Contenido de workflows.toml.
  #
  # Los valores de tier describen UNA tarea, no una etapa entera. Qué tier le
  # toca a cada etapa está compilado en shared/src/models.rs (resource_tier());
  # acá se define cuánto cuesta cada tier, y los overrides por etapa escapan del
  # tier para una sola.
  #
  # Ojo con la relación contra resources.ramGb de los nodos: con medium en
  # 12 GB y nodos de 16 GB entra UNA tarea medium por nodo.
  workflows = {
    tiers = {
      light = {
        cpu_cores = 1;
        ram_gb = 3.0;
      };
      medium = {
        cpu_cores = 1;
        ram_gb = 3.0;
      };
      heavy = {
        cpu_cores = 1;
        ram_gb = 3.0;
      };
    };

    download = {
      cpu_cores = 1;
      ram_gb = 3.0;
    };
    # build_store remuestrea la grilla entera en memoria: con 3 GB lo mató el
    # OOM killer en un dinsar de 4939x12819 (job f61b7526, 2026-12-10).
    results = {
      cpu_cores = 1;
      ram_gb = 6.0;
    };

    # Overrides por etapa. Ganan sobre el tier. Las claves son el nombre de la
    # etapa en snake_case, igual que las variantes del enum.
    isce2_overrides = {
      # Ejemplo, comentado: bajar pairs_misreg para que entren dos por nodo.
      # Los números de tier son provisionales y nadie midió el pico real —
      # medir antes de bajarlos, o el OOM killer lo mide por vos.
      filter_coherence = { cpu_cores = 1; ram_gb = 9.0; };
    };
    mintpy_overrides = { };
    miaplpy_overrides = { };
  };
}
