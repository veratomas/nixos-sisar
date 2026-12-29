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

  # Límites por rol (SISAR 0.5.1, migración 0025), de menor a mayor: normal,
  # pro, ultra, developer. Cada uno tiene al menos lo del anterior (el servidor
  # lo controla al arrancar y no levanta si no). El admin no es un rol de acá:
  # existe solo en ISAT. Los aplica solo el servidor, al aceptar el job.
  # 0 = sin tope. Qué significa cada clave: server/config.toml de sisar.
  userTiers = let
    # psi (MiaplPy) es la técnica más cara: solo developer (y los admins de
    # ISAT, que en SISAR son developer).
    sinPsi = [ "dinsar" "sbas" "ifgram" ];
    sinTope = {
      max_aoi_km2 = 0;
      max_side_km = 0;
      max_time_range_days = 0;
      max_concurrent_jobs = 0;
      max_jobs_per_month = 0;
      max_jobs_per_week = 0;
      max_acquisitions = 0;
      recent_acquisitions = true;
      orbit_choice = true;
      # Elegir el procesamiento: las opciones avanzadas de la Mini App y el
      # archivo de /config (looks, red, MintPy). Ultra, developer y, aunque su
      # rol no lo tenga, los admins de ISAT.
      custom_config = true;
      workflows = [ "dinsar" "sbas" "psi" "ifgram" ];
      sensors = [ "s1_burst" "saocom" "nisar" ];
    };
  in {
    # Zona de hasta 20 km de lado, 30 imágenes, 2 procesamientos por semana
    # (lunes a domingo, hora argentina) y de a uno; nada del último año; sin
    # elegir órbita.
    normal = sinTope // {
      max_side_km = 20;
      max_concurrent_jobs = 1;
      max_jobs_per_week = 2;
      max_acquisitions = 30;
      recent_acquisitions = false;
      orbit_choice = false;
      custom_config = false;
      workflows = sinPsi;
      sensors = [ "s1_burst" ];
    };
    # Hasta 60 km de lado y 30 imágenes, 5 a la vez.
    pro = sinTope // {
      max_side_km = 60;
      max_concurrent_jobs = 5;
      max_acquisitions = 30;
      custom_config = false;
      # /config y opciones avanzadas acotados: solo la red de ISCE2 y la
      # pasada. Hasta 3 conexiones, coherencia mínima hasta 0,4 y la
      # proporción de Delaunay hasta la de por defecto. Sin looks, MintPy,
      # cantidad de imágenes, zona ni fechas puntuales.
      limited_config = {
        connections_max = 3;
        min_date_coherence_max = 0.4;
      };
      workflows = sinPsi;
      sensors = [ "s1_burst" ];
    };
    # Sin topes, y otros satélites (SAOCOM, NISAR...). El bot todavía no
    # ofrece ultra: el servidor ya lo acepta.
    ultra = sinTope // { workflows = sinPsi; };
    developer = sinTope;
  };

  # Contenido de workflows.toml.
  #
  # Los valores de tier describen UNA tarea, no una etapa entera. Qué tier le
  # toca a cada etapa está compilado en shared/src/models.rs (resource_tier());
  # acá se define cuánto cuesta cada tier, y los overrides por etapa escapan del
  # tier para una sola.
  #
  # `ram_gb` es lo que cuesta UN núcleo: cada nodo le da a la etapa tantos
  # núcleos como pague su RAM libre (3 GB en 16 GB: 5), hasta los que tenga
  # libres. `cpu_cores` se ignora.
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
    # Sólo MiaplPy; el resto sigue en los tiers. phase_linking y unwrap_ifgram
    # se reparten en una tarea por parche y por par, en los nodos que tengan
    # lugar. Medido en tres jobs de 20 km: 0,15 GB por proceso de phase_linking
    # y de 3,4 a 4,4 GB por snaphu. A las otras tres, 3 GB no siempre les
    # alcanzaban y se repetían.
    miaplpy_overrides = {
      load_data = { cpu_cores = 1; ram_gb = 5.0; };
      phase_linking = { cpu_cores = 1; ram_gb = 1.0; };
      unwrap_ifgram = { cpu_cores = 1; ram_gb = 5.0; };
      ifgram_correction = { cpu_cores = 1; ram_gb = 5.0; };
      timeseries_correction = { cpu_cores = 1; ram_gb = 5.0; };
    };
  };
}
