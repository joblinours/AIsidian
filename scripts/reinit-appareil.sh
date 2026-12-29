#!/bin/sh
# Clean re-initialisation of a LiveSync device from the server (Linux, macOS, WSL).
#
# A LiveSync "Fetch" keeps local files that no longer exist on the server
# (stale copies of moved notes reappear as duplicates). The clean method,
# recommended by LiveSync, is to fetch into an empty vault:
#
#   1. Close Obsidian on this device.
#   2. reinit-appareil.sh prepare <vault>
#        moves the vault aside (dated backup), recreates an empty vault that
#        keeps .obsidian (plugins, theme, LiveSync settings) and drops
#        flag_fetch.md: on next start LiveSync rebuilds everything from the
#        server before touching any file.
#   3. Open Obsidian, choose "Overwrite all with remote files", wait.
#   4. reinit-appareil.sh compare <vault>
#        lists what the old vault had that the new one does not: stale copies
#        (the note exists elsewhere) versus files that only existed on this
#        device (to recover before deleting the backup).
#
# On Windows, from WSL: reinit-appareil.sh prepare "/mnt/c/Users/<me>/Documents/AIsidian"
set -eu

die() { printf 'Erreur : %s\n' "$*" >&2; exit 1; }

usage() {
  echo "Usage : $0 prepare|compare <chemin du vault>"
  exit 2
}

[ $# -eq 2 ] || usage
action=$1
vault=${2%/}
[ -n "$vault" ] || usage

# Files that are not notes or attachments of the vault.
is_internal() {
  case "$1" in
    .obsidian/* | .trash/* | .git/* | .livesync/* | flag_fetch.md | redflag*.md | .DS_Store | */.DS_Store) return 0 ;;
    *) return 1 ;;
  esac
}

prepare() {
  [ -d "$vault" ] || die "dossier introuvable : $vault"
  [ -d "$vault/.obsidian" ] || die "$vault n'est pas un vault Obsidian (pas de dossier .obsidian)"
  case "$vault" in *.avant-reinit-*) die "ce dossier est déjà une sauvegarde" ;; esac

  printf 'Obsidian est-il bien FERMÉ sur cet appareil ? [o/N] '
  read -r answer
  case "$answer" in o | O | oui | y | yes) ;; *) die "ferme Obsidian, puis relance la commande" ;; esac

  stamp=$(date +%Y%m%d-%H%M%S)
  backup="$vault.avant-reinit-$stamp"
  [ -e "$backup" ] && die "$backup existe déjà"

  mv "$vault" "$backup"
  mkdir "$vault"
  cp -R "$backup/.obsidian" "$vault/"
  cat > "$vault/flag_fetch.md" <<'EOF'
Self-hosted LiveSync : réinitialiser la synchronisation de cet appareil depuis le serveur.
Fichier créé par scripts/reinit-appareil.sh ; LiveSync le traite au démarrage.
EOF

  notes=$(find "$backup" -type f -name '*.md' -not -path '*/.obsidian/*' -not -path '*/.trash/*' | wc -l | tr -d ' ')
  cat <<EOF

Ancien vault mis de côté : $backup ($notes notes)
Nouveau vault prêt        : $vault (.obsidian conservé, flag_fetch.md déposé)

Étapes suivantes :
  1. Ouvre Obsidian sur ce vault. LiveSync propose de récupérer les données du serveur :
     choisis « Overwrite all with remote files » et attends la fin.
  2. Réactive la synchronisation automatique (désactivée par le Fetch) :
     Self-hosted LiveSync > Sync Settings > Synchronization Method : LiveSync.
  3. Si cet appareil utilisait le Hidden File Sync (plugins, thèmes) :
     Sync Settings > Enable Hidden File Sync > Fetch.
  4. Vérifie qu'aucune note unique n'a été perdue :
       $0 compare "$vault"
EOF
}

compare() {
  [ -d "$vault" ] || die "dossier introuvable : $vault"
  # The glob expands in lexical order; timestamped names sort chronologically.
  backup=""
  for b in "$vault".avant-reinit-*; do [ -d "$b" ] && backup=$b; done
  [ -n "$backup" ] || die "aucune sauvegarde $vault.avant-reinit-* trouvée"
  [ -e "$vault/flag_fetch.md" ] && echo "Attention : flag_fetch.md est encore présent, le Fetch n'a peut-être pas eu lieu (ouvre Obsidian d'abord)."

  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  : > "$tmp/same"; : > "$tmp/diff"; : > "$tmp/moved"; : > "$tmp/only"

  # Index of the new vault by file name, to recognise notes moved elsewhere.
  (cd "$vault" && find . -type f -print) | sed 's|^\./||' | while IFS= read -r rel; do
    is_internal "$rel" && continue
    printf '%s\t%s\n' "${rel##*/}" "$rel"
  done > "$tmp/index"

  (cd "$backup" && find . -type f -print) | sed 's|^\./||' | sort | while IFS= read -r rel; do
    is_internal "$rel" && continue
    if [ -f "$vault/$rel" ]; then
      if cmp -s "$backup/$rel" "$vault/$rel"; then echo "$rel" >> "$tmp/same"; else echo "$rel" >> "$tmp/diff"; fi
    else
      name=${rel##*/}
      where=$(awk -F '\t' -v n="$name" '$1 == n { print $2 }' "$tmp/index" | head -n 1)
      if [ -n "$where" ]; then printf '%s  ->  %s\n' "$rel" "$where" >> "$tmp/moved"; else echo "$rel" >> "$tmp/only"; fi
    fi
  done

  count() { wc -l < "$1" | tr -d ' '; }
  echo "Comparaison : $backup  ->  $vault"
  echo
  echo "Identiques au serveur                 : $(count "$tmp/same")"
  echo "Copies périmées (note rangée ailleurs) : $(count "$tmp/moved")"
  sed 's/^/    /' "$tmp/moved"
  echo "Contenu différent du serveur          : $(count "$tmp/diff")"
  sed 's/^/    /' "$tmp/diff"
  echo "UNIQUEMENT dans l'ancien vault        : $(count "$tmp/only")"
  sed 's/^/    /' "$tmp/only"
  echo
  if [ "$(count "$tmp/only")" -gt 0 ] || [ "$(count "$tmp/diff")" -gt 0 ]; then
    echo "À vérifier : les fichiers « UNIQUEMENT » et « différents » viennent de cet appareil."
    echo "Recopie ceux à garder dans le vault (par exemple dans 00-Inbox) : LiveSync les enverra."
  else
    echo "Rien d'unique dans l'ancien vault : la sauvegarde peut être supprimée."
  fi
  echo "Sauvegarde conservée : $backup"
}

case "$action" in
  prepare) prepare ;;
  compare) compare ;;
  *) usage ;;
esac
