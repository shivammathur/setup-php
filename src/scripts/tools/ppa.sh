# shellcheck shell=bash

# Function to try to set ubuntu or debian version.
set_base_version_id() {
  [[ "$ID" =~ ubuntu|debian ]] && return;
  if ! [ -d "$dist_info_dir" ]; then
    sudo mkdir -p "$dist_info_dir"
    get -q -n "$dist_info_dir"/os_releases.csv https://raw.githubusercontent.com/shivammathur/setup-php/develop/src/configs/os_releases.csv
  fi
  for base in ubuntu debian; do
    [[ "$ID_LIKE" =~ $base ]] && ID="$base" && VERSION_ID="$(grep -hr -m 1 "$VERSION_CODENAME" /usr/share/distro-info | cut -d ',' -f 1 | cut -d ' ' -f 1)" && break
  done
}

# Function to try to set ubuntu or debian codename.
set_base_version_codename() {
  [[ "$ID" =~ ubuntu|debian ]] && return;
  if [[ "$ID_LIKE" =~ ubuntu ]]; then
    [[ -n "$UBUNTU_CODENAME" ]] && VERSION_CODENAME="$UBUNTU_CODENAME" && return;
    [ -e "$upstream_lsb" ] && VERSION_CODENAME=$(grep 'CODENAME' "$upstream_lsb" | cut -d '=' -f 2) && return;
    VERSION_CODENAME=$(grep -E -m1 'deb .*ubuntu.com' "$list_file" | cut -d ' ' -f 3) && VERSION_CODENAME=${VERSION_CODENAME%-*}
  elif [[ "$ID_LIKE" =~ debian ]] || command -v dpkg >/dev/null; then
    ID_LIKE=debian
    [[ -n "$DEBIAN_CODENAME" ]] && VERSION_CODENAME="$DEBIAN_CODENAME" && return;
    update_lists && VERSION_CODENAME=$(apt-cache show tzdata | grep -m 1 Provides | cut -d '-' -f 2)
  fi
}

# Function to set base os details
set_base_version() {
  if [ -e /tmp/os-release ]; then
    # shellcheck source=/dev/null
    . /tmp/os-release
  else
    set_base_version_codename
    set_base_version_id
    printf "ID=%s\nVERSION_ID=%s\nVERSION_CODENAME=%s\n" "$ID" "$VERSION_ID" "$VERSION_CODENAME" | tee /tmp/os-release >/dev/null 2>&1
  fi
}

# Helper function to update package lists.
update_lists_helper() {
  local list=$1
  command -v sudo >/dev/null && SUDO=sudo
  if [[ -n "$list" ]]; then
    ${SUDO} apt-get update -o Dir::Etc::sourcelist="$list" -o Dir::Etc::sourceparts="-" -o APT::Get::List-Cleanup="0" -o APT::Update::Error-Mode=any
  else
    ${SUDO} apt-get update
  fi
}

# Search active APT files, including symlinks, without descending into directories.
grep_sources() (
  shopt -s nullglob
  local files=("$list_dir"/*.list "$list_dir"/*.sources)
  (( ${#files[@]} )) && grep -d skip -D skip "$@" -- "${files[@]}"
)

# Function to update the package lists.
update_lists() {
  local ppa=${1:-}
  local ppa_search=${2:-}
  local status_token=${3:-$ppa_search}
  local list=
  local status_file=/tmp/os_lists
  local hash_cmd force=${5:-} rotated_key=${6:-}
  # shellcheck disable=SC2034 # Fallback array for the options nameref.
  local -A defaults=()
  local -n options=${4:-defaults}
  if [[ -n "$ppa" && -n "$ppa_search" ]]; then
    if [ -f "$ppa_search" ]; then
      list="$ppa_search"
    else
      list="$(grep_sources -El -e "$ppa_search" 2>/dev/null | head -n 1)"
    fi
    [ -n "$list" ] || return 1
    if [[ -n "${options[key_url]:-}" ]]; then
      status_file="/tmp/os_lists_refresh_${list##*/}"
      if [[ -z "$force" && "${runner:-}" != self-hosted && -s "${options[keyring]:-}" && ! "${options[keyring]}" -nt "$status_file" ]]; then
        cmp -s "$list" "$status_file" && packages_index "$list" "$status_token" >/dev/null && return 0
      fi
    else
      hash_cmd="$(command -v sha256sum || command -v shasum)"
      if [ -n "$status_token" ] && [ -n "$hash_cmd" ]; then
        status_file=/tmp/os_lists_"$(echo -n "$status_token" | $hash_cmd | awk '{print $1}')"
      elif [ -n "$status_token" ]; then
        status_file=/tmp/os_lists_$(date +%s)
      fi
    fi
  elif [ -e "$list_file" ] && grep -Eq '^deb |^Types: *deb' "$list_file"; then
    list="$list_file"
  fi
  if [[ -n "$force" || -n "${options[key_url]:-}" || ! -e "$status_file" ]] ||
     { [[ -n "$ppa" ]] && ! packages_index "$list" "$status_token" >/dev/null; }; then
    local output
    if ! output=$(LC_ALL=C update_lists_helper "$list" 2>&1); then
      printf '%s\n' "$output" >&2
      [[ -n "${options[key_url]:-}" && "$output" =~ $missing_key ]] || return 1
      retry_repository_key "$ppa" "$list" "${BASH_REMATCH[2]}" "$rotated_key" "$4" || return 1
    fi
    if [[ -n "$ppa" && -z "$force" ]]; then
      packages_index "$list" "$status_token" >/dev/null || return 1
    fi
    if [[ -n "${options[key_url]:-}" ]]; then
      [[ -n "$force" || "${runner:-}" = self-hosted ]] || cp "$list" "$status_file"
    else
      touch "$status_file"
    fi
  fi
}

# Preserve an existing deb822 source, otherwise use the system default.
get_sources_format() {
  if [[ -n "${1:-}" && -s "$list_dir/$1.sources" ]]; then
    echo deb822
    return
  fi
  if [ -n "$sources_format" ]; then
    echo "$sources_format"
    return
  fi
  sources_format=deb
  if [ -e "$list_dir"/ubuntu.sources ] || [ -e "$list_dir"/debian.sources ]; then
    sources_format="deb822"
  elif ! [[ "$ID" =~ ubuntu|debian ]]; then
    find "$list_dir" -type f -name '*.sources' | grep -q . && sources_format="deb822"
  fi
  echo "$sources_format"
}

# Function to get sources file extension.
get_sources_extension() {
  [ "$1" = "deb822" ] && echo "sources" || echo "list"
}

# Function to merge two components strings.
merge_components() {
  local out=() t
  for t in $1 $2; do [[ $t && " ${out[*]} " != *" $t "* ]] && out+=("$t"); done
  printf '%s\n' "${out[*]}"
}

# Function to get fingerprint from an Ubuntu PPA.
ubuntu_fingerprint() {
  ppa="$1"
  ppa_uri="~${ppa%/*}/+archive/ubuntu/${ppa##*/}"
  get -s -n "" "${lp_api[0]}/$ppa_uri" | jq -er '.signing_key_fingerprint' 2>/dev/null \
  || get -s -n "" "${lp_api[1]}/$ppa_uri" | jq -er '.signing_key_fingerprint' 2>/dev/null \
  || { [ -n "${4:-}" ] && get -s -n "" "${4%.gpg}.fingerprint"; }
}


# Function to get fingerprint from a Debian PPA.
debian_fingerprint() {
  ppa=$1
  ppa_url=$2
  package_dist=$3
  release_pub=/tmp/"${ppa/\//-}".gpg
  get -q -n "$release_pub" "$ppa_url"/dists/"$package_dist"/Release.gpg
  gpg --list-packets "$release_pub" | grep -Eo 'fpr\sv4\s.*[a-zA-Z0-9]+' | head -n 1 | cut -d ' ' -f 3
}

# Check for a binary OpenPGP public keyring readable by APT.
is_gpg_keyring() {
  local keys
  [ -s "$1" ] && LC_ALL=C file -Lb -- "$1" | grep -Eiq '^(OpenPGP public key|PGP(/GPG)? (public key|key public ring))' || return 1
  keys=$(gpg --batch --with-colons --show-keys "$1" 2>/dev/null) || return 1
  [[ -z "${2:-}" ]] || awk -F: -v signer="$2" '$1 == "fpr" && $10 ~ (signer "$") {found=1} END {exit !found}' <<< "$keys"
}

# Function to add a GPG key.
add_key() (
  [ -n "${1:-}" ] || return 1
  ppa=$1
  ppa_url=$2
  package_dist=$3
  key_source=$4
  key_file=$5
  key_urls=("$key_source")
  local mirror=${6:-} signer=${7:-}
  if [[ -z "$key_source" || "$key_source" = "$ppa_url" ]]; then
    key_urls=()
    if fingerprint="$("${ID}"_fingerprint "$ppa" "$ppa_url" "$package_dist" "$mirror")" && [[ "$fingerprint" =~ ^[[:xdigit:]]+$ ]]; then
      sks_params="op=get&options=mr&exact=on&search=0x$fingerprint"
      key_urls=("${sks[@]/%/\/pks\/lookup\?"$sks_params"}")
    fi
  fi
  [ -z "$mirror" ] || key_urls+=("$mirror")
  local stage url input pending=
  stage="$(mktemp -d)" || return 1
  trap 'rm -rf "$stage"; if [ -n "$pending" ]; then sudo rm -f -- "$pending"; fi' EXIT
  for url in "${key_urls[@]}"; do
    input=$url
    if [ ! -f "$input" ]; then
      input="$stage/download"
      : > "$input"
      (get -q -n "$input" "$url") || continue
    fi
    gpg --batch --yes --dearmor --output "$stage/key.gpg" "$input" >/dev/null 2>&1 || continue
    is_gpg_keyring "$stage/key.gpg" "$signer" || continue
    if [[ "$input" -ef "$key_file" ]] && { [[ "$key_file" = *.asc ]] || cmp -s "$input" "$stage/key.gpg"; }; then
      return 0
    fi
    pending="$(sudo mktemp "$key_file.XXXXXXXX")" || return 1
    sudo install -m 644 "$stage/key.gpg" "$pending" && sudo mv -f -- "$pending" "$key_file"
    return
  done
  return 1
)

# APT identifies .list lines and .sources stanzas by number. Keep unrelated entries.
stage_source_removal() {
  local file=$1 keep=$2 targets entry url suite type component remove=' ' other='' mirror=${options[mirror]:-$mirror_url}
  targets=$(apt-get -o Dir::Etc::sourcelist="$file" -o Dir::Etc::sourceparts=- indextargets --no-release-info \
    --format "\$(SOURCESENTRY) \$(REPO_URI) \$(RELEASE) \$(IDENTIFIER) \$(COMPONENT)") || return 1
  while read -r entry url suite type component; do
    [[ -n "$entry" ]] || continue
    entry=${entry##*:}
    url=${url%/}
    if [[ "$suite" = "$package_dist" && ( "$url" = "${ppa_url%/}" || "$url" = "${mirror%/}" ||
          ( "${ppa_url%/}" = https://packages.sury.org/php && "$url" = mirror+file:/etc/apt/setup-php-sury-mirrors.txt ) ||
          "${url#*://}" = "ppa.launchpad.net/$ppa/ubuntu" || "${url#*://}" = "ppa.launchpadcontent.net/$ppa/ubuntu" ||
          "${url#*://}" = "ppa.setup-php.com/$ppa/ubuntu" ) ]]; then
      remove+="$entry "
      [[ "$type" != Sources ]] || source_components=$(merge_components "$source_components" "$component")
    else
      other+="$entry $url $suite"$'\n'
    fi
  done <<< "$targets"
  [[ "$remove" != ' ' ]] || return 0
  awk -v remove="$remove" -v other="$other" -v format="${file##*.}" '
    function replace_field(record, field, value) {
      if (!match(tolower(record), "(^|\n)" tolower(field) ":[^\n]*(\n[ \t][^\n]*)*")) exit 1
      return substr(record, 1, RSTART-1) (RSTART == 1 ? "" : "\n") field ": " value substr(record, RSTART+RLENGTH)
    }
    BEGIN {
      if (format == "sources") { RS="\r?\n([ \t]*\r?\n)+"; ORS="\n\n" }
      count=split(other, targets, "\n")
    }
    format == "sources" && !/(^|\n)[^# \t\r\n]/ { print; next }
    !index(remove, " " ++n " ") { print; next }
    # Keep each unrelated URI/suite pair in a shared stanza with its original options.
    format == "sources" {
      for (i=1; i<=count; i++) {
        split(targets[i], target, " ")
        if (target[1] == n && !seen[targets[i]]++)
          print replace_field(replace_field($0, "URIs", target[2]), "Suites", target[3])
      }
    }
  ' "$file" > "$keep"
}

# Function to write a list file.
write_list() {
  local type=$1
  local ppa=$2
  local url=$3
  local suite=$4
  local components=$5
  local key_file=$6
  local list_basename="${8:-${ppa%%/*}-$ID-${ppa#*/}-$suite}"
  local arch by_hash='' types=deb dest
  [[ -z "${7:-}" || "${url%/}" != "${7%/}" ]] || by_hash=' by-hash=force'
  [[ -z "${source_components:-}" || "$source_components" != "$components" ]] || types='deb deb-src'
  arch="$(dpkg --print-architecture)"
  if [ "$type" = "deb822" ]; then
    dest="$list_dir/$list_basename.sources"
    cat <<EOF | sudo tee "$dest" >/dev/null || return 1
Types: $types
URIs: $url
Suites: $suite
Components: $components
Architectures: $arch
Signed-By: $key_file
EOF
    if [[ -n "$by_hash" ]]; then echo 'By-Hash: force' | sudo tee -a "$dest" >/dev/null || return 1; fi
    if [[ -n "${source_components:-}" && "$types" = deb ]]; then
      local stanza
      stanza=$(awk -v c="$source_components" '/^Types:/ {$0="Types: deb-src"} /^Components:/ {$0="Components: " c} {print}' "$dest") || return 1
      printf '\n%s\n' "$stanza" | sudo tee -a "$dest" >/dev/null
    fi
  else
    dest="$list_dir/$list_basename.list"
    echo "deb [arch=$arch signed-by=$key_file$by_hash] $url $suite $components" | sudo tee "$dest" >/dev/null || return 1
    if [[ -n "${source_components:-}" ]]; then
      echo "deb-src [arch=$arch signed-by=$key_file$by_hash] $url $suite $source_components" | sudo tee -a "$dest" >/dev/null
    fi
  fi
}

# Use APT to match enabled sources in either format, regardless of signing options.
check_lists() {
  local primary=${1%/} suite=$2 mirror=${3%/} targets url component entry type
  check_lists_file=
  check_lists_components=
  check_lists_url=
  check_lists_sources=()
  targets=$(apt-get -o Dir::Etc::sourcelist="${list_dir%/*}/sources.list" -o Dir::Etc::sourceparts="$list_dir" \
    indextargets --no-release-info --format "\$(REPO_URI) \$(COMPONENT) \$(IDENTIFIER) \$(SOURCESENTRY)" "Release: $suite") || return 2
  while read -r url component type entry; do
    [[ -n "$entry" ]] || continue
    url=${url%/}
    [[ "$url" = "$primary" || "$url" = "$mirror" ||
       ( "$primary" = https://packages.sury.org/php && "$url" = mirror+file:/etc/apt/setup-php-sury-mirrors.txt ) ]] || continue
    if [[ "$type" = Sources ]]; then
      check_lists_sources+=("${entry%:*}")
      continue
    fi
    [[ "$type" = Packages ]] || continue
    [[ -z "$check_lists_file" || ( "$check_lists_file" = "${entry%:*}" && "$check_lists_url" = "$url" ) ]] || continue
    check_lists_file=${entry%:*}
    check_lists_url=$url
    check_lists_components=$(merge_components "$check_lists_components" "$component")
  done <<< "$targets"
  [[ -n "$check_lists_file" ]]
}

# Add a sources list, trying the optional mirror URL if the primary fails.
add_list() (
  [ -n "${1:-}" ] || return 1
  local lock_fd
  exec {lock_fd}<"$list_dir" && flock "$lock_fd" || return 1
  ppa=$1
  ppa_url=${2:-"$lpc_ppa/$ppa/ubuntu"}
  key_source=${3:-"$ppa_url"}
  package_dist=${4:-"$VERSION_CODENAME"}
  branches=${5:-main}
  local mirror_url=${6:-} by_hash_url='' urls=("$ppa_url")
  # shellcheck disable=SC2034 # Fallback array for the options nameref.
  local -A defaults=()
  local -n options=${7:-defaults}
  [[ -z "$mirror_url" ]] || urls+=("$mirror_url")
  [[ "${options[mirror_by_hash]:-}" != force ]] || by_hash_url=$mirror_url
  local list_format source previous='' force='' rotated='' key_file
  local list_basename=${options[source_basename]:-${ppa%%/*}-$ID-${ppa#*/}-$package_dist}
  list_format=$(get_sources_format "${options[source_basename]:-}")
  source="$list_basename.$(get_sources_extension "$list_format")"
  local active="$list_dir/$source" merged
  [[ -z "$mirror_url" && -z "${options[key_url]:-}" ]] || force=--force
  if check_lists "$ppa_url" "$package_dist" "${options[mirror]:-$mirror_url}"; then
    previous=$check_lists_file
    merged=$(merge_components "$check_lists_components" "$branches")
    if [[ "$merged" = "$check_lists_components" && ( "$check_lists_url" != mirror+file:* || -s "${check_lists_url#mirror+file:}" ) ]] &&
       { [[ -z "$force" || "$previous" != "$active" ]] || ! grep -Fq "${options[keyring]:-}" "$active"; }; then
      update_lists "$ppa" "$previous" "$check_lists_url|$package_dist|$branches" "${7:-}" && return 0
      [[ -n "$mirror_url" ]] || return 1
      if [[ "$check_lists_url" = "${ppa_url%/}" ]]; then urls=("$mirror_url" "$ppa_url"); fi
    fi
    [[ "${options[component_policy]:-merge}" != merge ]] || branches=$merged
  elif (( $? != 1 )); then
    return 1
  fi

  local stage key url index cached routes
  stage=$(mktemp -d /tmp/setup-php-list.XXXXXXXX) || return 1
  trap 'rm -rf "$stage"' EXIT
  chmod 755 "$stage" || return 1
  local obsolete=() file keep source_components=
  for file in "${@:8}" "$list_dir/${ppa/\//-}".{list,sources} "$list_dir/${source%.*}".{list,sources} "$previous" "${check_lists_sources[@]}"; do
    keep="$stage/${file//\//_}.keep"
    [[ -f "$file" && ! -e "$keep" ]] || continue
    stage_source_removal "$file" "$keep" || return 1
    [[ ! -e "$keep" || ( "$file" = "$active" && ! -s "$keep" ) ]] || obsolete+=("$file")
  done
  keep="$stage/${active//\//_}.keep"
  if [[ -e "$active" || -L "$active" ]] && [[ ! -e "$keep" || -s "$keep" ]]; then
    list_basename="setup-php-$list_basename"
    source="setup-php-$source"
    active="$list_dir/$source"
    [[ ! -e "$active" && ! -L "$active" || ( "$previous" = "$active" && ! -s "$stage/${active//\//_}.keep" ) ]] || return 1
  fi
  local stamp="${RUNNER_TEMP:-/tmp}/os_lists_$source"
  key_file=${options[keyring]:-"$key_dir/${ppa/\//-}-keyring.gpg"}
  key="$stage/key.gpg"
  if [ -f "$key_source" ]; then key=$key_source; key_file=$key; fi
  add_key "$ppa" "$ppa_url" "$package_dist" "$key_source" "$key" "${options[key_mirror]:-}" || return 1

  if [[ -n "$force" && ${#obsolete[@]} -eq 0 && -s "$stamp" && ! "$key" -nt "$stamp" && -n "$(find "$stamp" -mtime -1 -print)" ]] &&
     { IFS= read -r cached && IFS= read -r index && IFS= read -r routes && cmp -s - "$list_dir/$source"; } < "$stamp" &&
     [[ -s "$index" && "$routes" = "$ppa_url|$mirror_url" && ( "$cached" = "$ppa_url" || "$cached" = "$mirror_url" ) ]]; then
    list_dir="$stage" write_list "$list_format" "$ppa" "$cached" "$package_dist" "$branches" "$key" "$by_hash_url" "$list_basename" || return 1
    if cmp -s "$stage/$source" "$active" && { [[ "$branches" != *" "* ]] || packages_index "$active" "$cached|$package_dist|$branches" >/dev/null; }; then
      if [[ -n "${options[refresh_on]:-}" && "${runner:-}" = "${options[refresh_on]}" ]]; then
        update_lists "$ppa" "$active" "$cached|$package_dist|$branches" "${7:-}" || return 1
      fi
      return 0
    fi
  fi

  # Remove the old files before adding the repository. Restore them if APT rejects every candidate.
  local backup="$stage/previous" writing='' saved=() i
  mkdir -m 700 "$backup" || return 1
  trap 'if (( $? )); then
    [[ -z "$writing" ]] || sudo rm -f -- "$active"
    for i in "${!saved[@]}"; do
      sudo mv -- "$backup/$i" "${saved[i]}" || exit 1
    done
  fi
  rm -rf -- "$stage"' EXIT
  for file in "${obsolete[@]}" "$active"; do
    [[ -f "$file" ]] || continue
    sudo mv -- "$file" "$backup/${#saved[@]}" || return 1
    saved+=("$file")
    keep="$stage/${file//\//_}.keep"
    [[ ! -s "$keep" ]] || sudo install -m 644 "$keep" "$file" || return 1
  done
  writing=1
  [[ -z "${options[key_url]:-}" ]] || rotated="$stage/rotated.gpg"
  for url in "${urls[@]}"; do
    list_dir="$stage" write_list "$list_format" "$ppa" "$url" "$package_dist" "$branches" "$key" "$by_hash_url" "$list_basename" || return 1
    sudo install -m 644 "$stage/$source" "$active" || return 1
    update_lists "$ppa" "$active" "${url}|${package_dist}|${branches}" "${7:-}" "$force" "$rotated" || continue
    if [[ -n "$force" ]]; then index=$(packages_index "$active" "$url|$package_dist|$branches") || continue; fi
    if [[ -n "$rotated" ]] && grep -Fq "$rotated" "$active"; then key=$rotated; key_file=${options[keyring]}; fi
    if [[ "$key" != "$key_file" ]]; then
      add_key "$ppa" "$url" "$package_dist" "$key" "$key_file" || return 1
      list_with_key "$active" "$key_file" > "$stage/source" && sudo install -m 644 "$stage/source" "$active" || return 1
    fi
    if [[ -n "$force" ]]; then
      { printf '%s\n' "$url" "$index" "$ppa_url|$mirror_url" && cat "$active"; } > "$stage/stamp" && mv -f "$stage/stamp" "$stamp" || return 1
      sudo rm -f "/tmp/os_lists_refresh_$source" || return 1
    fi
    return 0
  done
  return 1
)

# Find a PPA source by URL.
check_list() {
  local url=${2:-"$lpc_ppa/$1/ubuntu"} suite=${3:-"$VERSION_CODENAME"} branches=${4:-main}
  check_lists "$url" "$suite" "${5:-}" || return 1
  [[ "$(merge_components "$check_lists_components" "$branches")" = "$check_lists_components" ]] || return 1
  printf '%s\n' "$check_lists_file"
}

# Function to check if ubuntu ppa is up
is_ubuntu_ppa_up() {
  [ -n "${1:-}" ] || return 1
  ppa=$1
  curl -s --connect-timeout 10 --max-time 10 --head --fail "$lpc_ppa/$ppa/ubuntu/dists/$VERSION_CODENAME/Release" > /dev/null
}

# A successful APT update can still omit Packages for a missing component.
packages_index() {
  local indexes index url suite components component first=''
  local -A available=()
  local filters=('Identifier: Packages')
  IFS='|' read -r url suite components <<< "${2:-}"
  [[ -z "$suite" ]] || filters+=("Release: $suite" "Repo-URI: ${url%/}/")
  indexes=$(apt-get -o Dir::Etc::sourcelist="$1" -o Dir::Etc::sourceparts=- indextargets --format "\$(COMPONENT) \$(FILENAME)" "${filters[@]}") || return 1
  while read -r component index; do
    [[ -s "$index" ]] || continue
    available[$component]=$index
    [[ -n "$first" ]] || first=$index
  done <<< "$indexes"
  for component in $components; do
    [[ -n "${available[$component]:-}" ]] || return 1
  done
  [[ -n "$first" ]] && printf '%s\n' "$first"
}

# Configure the signing key and add or refresh the requested repository.
configure_repository() (
  local repo=$1 operation=$2 requested_url=$4 suite=$5 branches=$6
  # shellcheck disable=SC2034 # Fallback array for the legacy_files nameref.
  local -a no_files=()
  local -n legacy_files=${3:-no_files}
  shift 6
  local -A archive=([suite]="$suite")
  local setting
  for setting in "$@"; do archive[${setting%%=*}]=${setting#*=}; done

  local -a curl_opts=("${curl_opts[@]}" --connect-timeout 5 --max-time 15)
  if [[ "$operation" != add_list ]]; then
    local mirror=${archive[mirror]:-}
    [[ -z "$requested_url" ]] || mirror=
    "$operation" "$repo" "${requested_url:-${archive[url]}}" "$suite" "$branches" "$mirror" archive
    return
  fi
  local key=${archive[packaged_key]:-} mirror_url=${archive[mirror]:-}
  [[ "${archive[fallback]:-}" != disabled ]] || mirror_url=
  if is_gpg_keyring "${archive[keyring]}"; then
    key=${archive[keyring]}
  elif ! is_gpg_keyring "$key"; then
    key=${archive[key_url]}
  fi
  if [[ "${debug:-}" = debug ]]; then branches=${archive[debug_components]:-$branches}; fi
  add_list "$repo" "${archive[url]}" "$key" "$suite" "$branches" "$mirror_url" archive "${legacy_files[@]}"
)

# Select the repository settings for the requested PPA.
add_ppa() (
  set_base_version
  local operation=add_list
  case "${1:-}" in
    --check) operation=check_list; shift ;;
    --update) operation=update_list; shift ;;
  esac
  local ppa=${1:-ondrej/php} suite=${4:-$VERSION_CODENAME} branches=${5:-main}
  local name=${ppa##*/} primary="https://packages.sury.org" mirror="https://ppa.setup-php.com"
  # shellcheck disable=SC2034 # Passed by name to configure_repository.
  local ppa_files=(
    "$list_dir/${ppa/\//-}".{list,sources} "$list_dir/${ppa%%/*}-$ID-$name-$suite".{list,sources}
    "$list_dir/sp-$name".{list,sources} "$list_dir/sp-$ID-$name-$suite".{list,sources}
  )
  local settings=(
    "$operation" ppa_files "${2:-}" "$suite" "$branches" "source_basename=$name"
    "url=$primary/$name/" "key_url=$primary/$name/apt.gpg" "key_mirror=$mirror/keys/sury/$name.gpg"
    "keyring=$key_dir/debsuryorg-archive-keyring.gpg"
  )
  case "$ID/$ppa" in
    ubuntu/ondrej/php)
      configure_repository "$ppa" "${settings[@]}" "mirror=$mirror/sury/" mirror_by_hash=force component_policy=replace ;;
    debian/ondrej/php)
      configure_repository "$ppa" "${settings[@]}" "mirror=$mirror/sury/" fallback=disabled \
        refresh_on=self-hosted 'debug_components=main/debug main' ;;
    ubuntu/ondrej/apache2|debian/ondrej/apache2)
      configure_repository "$ppa" "${settings[@]}" "mirror=$mirror/apache2/" mirror_by_hash=force component_policy=replace \
        'debug_components=main/debug main' ;;
    *)
      if [[ "$operation" = add_list ]]; then
        add_list "$ppa" "${2:-}" "${3:-}" "$suite" "$branches"
      else
        "$operation" "$ppa" "${2:-}" "$suite" "$branches"
      fi ;;
  esac
)

# Replace a single Signed-By keyring, preserving the rest of a deb or deb822 source.
list_with_key() {
  awk -v key="$2" '
    /^Signed-By:[[:blank:]]+\/[^[:space:]]+$/ { $0 = "Signed-By: " key; changed = 1 }
    /^deb(-src)?[[:blank:]]/ && match($0, /[[:blank:][]signed-by=\/[^],[:space:]]+[][:blank:]]/) {
      $0 = substr($0, 1, RSTART) "signed-by=" key substr($0, RSTART + RLENGTH - 1)
      changed = 1
    }
    { print }
    END { exit !changed }
  ' "$1"
}

# Retry an APT update with the missing signing key.
retry_repository_key() (
  local ppa=$1 list=$2 signer=$3 selected stage candidate
  local -n config=$5
  local stamp="${RUNNER_TEMP:-/tmp}/os_lists_${list##*/}" mirror=${config[mirror]:-}
  selected=$(apt-get -o Dir::Etc::sourcelist="$list" -o Dir::Etc::sourceparts=- indextargets --no-release-info --format "\$(REPO_URI)" | sort -u) || return 1
  [[ -n "$selected" && ( "${selected%/}" = "${config[url]%/}" || "${selected%/}" = "${mirror%/}" ) ]] || return 1
  stage=$(mktemp -d /tmp/setup-php-key.XXXXXXXX) || return 1
  trap 'if (( $? != 0 )); then rm -f -- "$stamp"; fi; rm -rf "$stage"' EXIT
  chmod 755 "$stage" || return 1
  candidate=${4:-$stage/key.gpg}
  if ! grep -Fxqs "$signer" "$candidate.signer"; then
    printf '%s\n' "$signer" > "$candidate.signer" && rm -f "$candidate" || return 1
    add_key "$ppa" "${config[url]}" "${config[suite]:-$VERSION_CODENAME}" "${config[key_url]}" "$candidate" "${config[key_mirror]:-}" "$signer" || return 1
  fi
  [[ -s "$candidate" ]] || return 1
  local retry="$stage/${list##*/}"
  list_with_key "$list" "$candidate" > "$retry" && update_lists_helper "$retry" || return 1
  if [[ -z "${4:-}" ]]; then
    local key=${config[keyring]}
    add_key "$ppa" "${config[url]}" "${config[suite]:-$VERSION_CODENAME}" "$candidate" "$key" && list_with_key "$list" "$key" > "$retry" || return 1
    if [[ -f "$stamp" ]] && tail -n +4 "$stamp" | cmp -s - "$list"; then
      { head -n 3 "$stamp" && cat "$retry"; } > "$stage/stamp" && mv -f "$stage/stamp" "$stamp" || return 1
    fi
  fi
  sudo install -m 644 "$retry" "$list"
)

# Refresh an installed source by repository name or an explicit URL.
update_list() (
  local lock_fd
  exec {lock_fd}<"$list_dir" && flock "$lock_fd" || return 1
  check_list "$@" >/dev/null || return 1
  update_lists "$1" "$check_lists_file" "$check_lists_url|${3:-$VERSION_CODENAME}|${4:-main}" "${6:-}"
)

# Use the same repository configuration for detection, setup and refresh.
check_ppa() {
  check_lists_file=$(add_ppa --check "$1" "${2:-}" '' "${3:-}" "${4:-}")
}

update_ppa() {
  add_ppa --update "$@"
}

# Variables
sources_format=
check_lists_file=
list_dir='/etc/apt/sources.list.d'
list_file="/etc/apt/sources.list.d/$ID.sources"
[ -e "$list_file" ] || list_file='/etc/apt/sources.list'
upstream_lsb='/etc/upstream-release/lsb-release'
lp_api=(
  'https://api.launchpad.net/1.0'
  'https://api.launchpad.net/devel'
)
lpc_ppa='https://ppa.launchpadcontent.net'
key_dir='/usr/share/keyrings'
dist_info_dir='/usr/share/distro-info'
missing_key='(NO_PUBKEY|Missing key) ([[:xdigit:]]{16,64})'
sks=(
  'https://keyserver.ubuntu.com'
  'https://pgp.mit.edu'
  'https://keys.openpgp.org'
)
