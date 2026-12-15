# Grafos de código de SISAR y de ISAT, hechos con graphify.
#
# Se arman al compilar, desde los mismos commits que fija flake.lock (los
# inputs `sisar` e `isat`): cada `nixos-rebuild` o `sisar-deploy` que cambia
# un commit rehace su grafo, y uno que no cambia nada lo reutiliza del store.
# Quedan en /etc/graphify/<nombre>/:
#
#   graph.json       el grafo completo (nodos, aristas, comunidades)
#   GRAPH_REPORT.md  el resumen: comunidades, nodos centrales, sorpresas
#   graph.html       la vista interactiva de graphify
#   COMMIT           el commit del que salió
#
# Consultas: `graphify query "…" --graph /etc/graphify/sisar/graph.json`,
# también `explain` y `path` (ver `graphify --help`).
#
# La portada de ISAT dibuja el de SISAR sin un solo nombre (modules/isat.nix
# arma data/grafo.json con la forma y nada más).
#
# `graphify update` extrae con tree-sitter, sin LLM ni red: los grafos no
# tienen comunidades con nombre puesto por un modelo, sólo los de graphify.
{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:
let
  # El paquete de nixpkgs (0.9.91) se relanza con PYTHONHASHSEED=0 para que el
  # resultado sea reproducible, y en el relanzamiento pierde sus dependencias:
  # «No module named graphify». Con la variable ya puesta no se relanza.
  graphify = pkgs.symlinkJoin {
    name = "graphify-${pkgs.unstable.graphify.version}";
    paths = [ pkgs.unstable.graphify ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      for b in $out/bin/*; do
        wrapProgram "$b" --set-default PYTHONHASHSEED 0
      done
    '';
  };

  # `ignorar`: código de terceros copiado en el repo, que tapaba al propio (el
  # snaphu en C de isce2 y mintpy era la mitad del grafo de SISAR).
  grafo =
    nombre: src: ignorar:
    pkgs.runCommand "grafo-${nombre}-${src.shortRev or "local"}" { nativeBuildInputs = [ graphify ]; } ''
      cp -r ${src} repo
      chmod -R u+w repo
      cd repo
      printf '%s\n' ${lib.escapeShellArgs ignorar} > .graphifyignore
      HOME=$TMPDIR graphify update .
      mkdir $out
      cp graphify-out/graph.json graphify-out/GRAPH_REPORT.md graphify-out/graph.html $out/
      echo ${src.rev or "sin-commit"} > $out/COMMIT
    '';
in
{
  options.sisar.grafos = lib.mkOption {
    type = lib.types.attrsOf lib.types.package;
    readOnly = true;
    description = "Los grafos de graphify de cada repo, por nombre.";
  };

  config = {
    sisar.grafos = {
      sisar = grafo "sisar" inputs.sisar [ "containers/*/scripts/snaphu/" ];
      isat = grafo "isat" inputs.isat [ "frontend/vendor/" ];
    };

    environment.etc = lib.mapAttrs' (
      nombre: g: lib.nameValuePair "graphify/${nombre}" { source = g; }
    ) config.sisar.grafos;

    environment.systemPackages = [ graphify ];
  };
}
