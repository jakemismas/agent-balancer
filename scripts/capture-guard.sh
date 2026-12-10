# Sourced by scripts/capture-readme.sh and scripts/readme-fixture.sh: the checks that keep the
# README capture and its made-up homes away from the real home. It runs nothing when sourced but
# the unset below, which clears REAL_HOME, RUN and MARK, so only lines after the source line set
# them: the scripts take REAL_HOME from user_home, and only a test hands the checks a stand-in.
# Each check refuses with exit 1 unless it can show the folder is safe, and none writes a file but
# check_home's list of links in the run folder.
unset REAL_HOME RUN MARK

# Prints why to stderr, named after the calling script, and exits 1.
guard_refuse() {
  local me=${0##*/}
  echo "${me%.sh}: $*" >&2
  exit 1
}

# Prints the real path of the existing folder $1, links resolved and each name as the disk spells
# it. bash's pwd -P keeps the case it was given, and a case-insensitive disk takes .CLAUDE for
# .claude.
real_folder() {
  local real
  real="$(/bin/realpath "$1" 2> /dev/null)" || return 1
  [ -d "$real" ] || return 1
  printf '%s\n' "$real"
}

# Prints $1 with A to Z lowered, so names that differ only in case compare equal.
lower() {
  printf '%s' "$1" | LC_ALL=C tr 'A-Z' 'a-z'
}

# Prints the home folder the user database names for this user, by its real path; HOME plays no
# part.
user_home() {
  local listed real
  listed="$(dscl . -read "/Users/$(id -un)" NFSHomeDirectory 2> /dev/null \
    | sed -n 's/^NFSHomeDirectory: //p')" \
    || guard_refuse "cannot read the home folder from the user database"
  case "$listed" in /?*) ;; *) guard_refuse "cannot read the home folder from the user database" ;; esac
  real="$(real_folder "$listed")" || guard_refuse "cannot resolve the home folder"
  printf '%s\n' "$real"
}

# Prints the real path the folder $1 has, or will have once made: the real path of its nearest
# existing parent and the names below it, none of them . or .. or empty. Refuses the home itself
# and anything inside its .claude or .agent-balancer, in any case, so a caller checks before it
# makes a folder.
safe_folder() {
  local path=$1 rest="" name base home
  case "${REAL_HOME:-}" in /?*) ;; *) guard_refuse "no home folder to check against" ;; esac
  case "$path" in /*) ;; *) path="$PWD/$path" ;; esac
  while [ "$path" != / ] && [ "${path%/}" != "$path" ]; do path=${path%/}; done
  while [ ! -e "$path" ] && [ ! -L "$path" ]; do
    name=${path##*/}
    case "$name" in "" | . | ..) guard_refuse "the folder names . or .. or an empty part: $1" ;; esac
    rest="/$name$rest"
    path=${path%/*}
    [ -n "$path" ] || path=/
  done
  base="$(real_folder "$path")" || guard_refuse "cannot resolve $path"
  [ "$base" != / ] || base=""
  path="$base$rest"
  [ -n "$path" ] || path=/
  # A name still to be made keeps the case it was given.
  home="$(lower "$REAL_HOME")"
  case "$(lower "$path")/" in
    "$home/" | "$home/.claude/"* | "$home/.agent-balancer/"*)
      guard_refuse "the folder must not be the home or inside its .claude or .agent-balancer: $1" ;;
  esac
  printf '%s\n' "$path"
}

# Whether $1 is a regular file, not a link, with one link to it, so it is no other file's name.
plain_file() {
  [ -f "$1" ] && [ ! -L "$1" ] && [ "$(/usr/bin/stat -f %l "$1" 2> /dev/null)" = 1 ]
}

# Refuses unless the folder $1 is a fixture this run made: its own real path, a direct child of
# the run's fixtures folder, not the home and not above it, holding the run's marker and a fake
# claude as plain files, and no link that leads outside it.
check_home() {
  local h=$1 real link target list home low
  case "${REAL_HOME:-}" in /?*) ;; *) guard_refuse "no home folder to check against" ;; esac
  case "${RUN:-}" in /?*) ;; *) guard_refuse "no run folder to check against" ;; esac
  case "${MARK:-}" in "" | *[!0-9a-f]*) guard_refuse "no marker of this run to check against" ;; esac
  [ "${#MARK}" -eq 32 ] || guard_refuse "no marker of this run to check against"
  real="$(real_folder "$h")" || guard_refuse "cannot resolve the fixture $h"
  [ "$real" = "$h" ] || guard_refuse "the fixture is not its own real path: $h"
  case "$real" in
    "$RUN"/fixtures/*/*) guard_refuse "the fixture is nested: $real" ;;
    "$RUN"/fixtures/?*) ;;
    *) guard_refuse "the fixture is not in this run's fixtures folder: $real" ;;
  esac
  home="$(lower "$REAL_HOME")"
  low="$(lower "$real")"
  [ "$low" != "$home" ] || guard_refuse "the fixture is the home folder"
  case "$home/" in "$low"/*) guard_refuse "the fixture holds the home folder" ;; esac
  plain_file "$real/.readme-capture-$MARK" \
    || guard_refuse "the fixture has no marker of this run: $real"
  plain_file "$real/.local/bin/claude" || guard_refuse "the fixture has no plain fake claude: $real"
  # A folder find cannot read hides its links, so find must list the whole fixture.
  list="$RUN/fixture-links"
  find "$real" -type l -print0 > "$list" \
    || guard_refuse "cannot list every link in the fixture: $real"
  while IFS= read -r -d '' link; do
    target="$(/bin/realpath "$link" 2> /dev/null)" \
      || guard_refuse "a link in the fixture leads nowhere: $link"
    case "$target" in
      "$real" | "$real"/*) ;;
      *) guard_refuse "a link in the fixture leads outside it: $link" ;;
    esac
  done < "$list"
}
