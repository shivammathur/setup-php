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
        cmp -s "$list" "$status_file" && return 0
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
  if [[ -n "$force" || -n "${options[key_url]:-}" || ! -e "$status_file" ]]; then
    local output
    if ! output=$(LC_ALL=C update_lists_helper "$list" 2>&1); then
      printf '%s\n' "$output" >&2
      [[ -n "${options[key_url]:-}" && "$output" =~ $missing_key ]] || return 1
      retry_repository_key "$ppa" "$list" "${BASH_REMATCH[2]}" "$rotated_key" "$4" || return 1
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

# Function to escape regex special characters.
escape_regex() {
  printf '%s' "$1" | sed -e 's/[][\.^$*+?{}()|\/]/\\&/g'
}

# Function to merge two components strings.
merge_components() {
  local out=() t
  for t in $1 $2; do [[ $t && " ${out[*]} " != *" $t "* ]] && out+=("$t"); done
  printf '%s\n' "${out[*]}"
}

# Function to merge components from a file.
merge_components_from_file() {
  local path=$1
  local incoming=$2
  local current=
  if [ -n "$path" ] && [ -e "$path" ]; then
    if grep -Eq '^Components:' "$path"; then
      current="$(grep -E '^Components:' "$path" | head -n 1 | cut -d ':' -f 2 | xargs)"
    else
      current="$(sed -E -n 's/^deb[[:space:]]+(\[[^]]*\][[:space:]]+)?[^[:space:]]+[[:space:]]+[^[:space:]]+[[:space:]]+//p' "$path" | head -n 1 | xargs)"
    fi
  fi
  local merged
  merged="$(merge_components "$current" "$incoming")"
  if [[ -z "$merged" || ( "$merged" = "$current" && "${3:-}" != --all ) ]]; then
    return 1
  fi
  printf '%s\n' "$merged"
}

# Function to get repo patterns based on format.
get_repo_patterns() {
  local list_format=$1
  local ppa_url=$2
  local package_dist=$3
  local branches=$4
  local escaped_url
  local escaped_dist
  local escaped_branches
  escaped_url="$(escape_regex "$ppa_url")"
  escaped_dist="$(escape_regex "$package_dist")"
  escaped_branches="$(escape_regex "$branches")"
  local deb_primary="^deb[[:space:]]+(\\[[^]]*\\][[:space:]]+)?${escaped_url}[[:space:]]+${escaped_dist}[[:space:]]"
  local deb_secondary="^deb[[:space:]]+(\\[[^]]*\\][[:space:]]+)?${escaped_url}[[:space:]]+${escaped_dist}[[:space:]]+.*${escaped_branches}([[:space:]]|$)"
  local deb822_primary="^URIs: ${escaped_url}$"
  local deb822_secondary="^Suites: ${escaped_dist}$"
  if [ "$list_format" = "deb822" ]; then
    printf '%s|%s\n' "$deb822_primary" "$deb822_secondary"
  else
    printf '%s|%s\n' "$deb_primary" "$deb_secondary"
  fi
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

# Function to handle existing list files.
handle_existing_list() {
  local ppa=$1
  local list_format=$2
  local branches=$3
  local merged_components
  if [ -z "$check_lists_file" ]; then
    echo "Repository $ppa ($branches) already exists" && return 1
  fi
  if merged_components="$(merge_components_from_file "$check_lists_file" "$branches")"; then
    printf '%s\n' "$merged_components" && return 0
  fi
  if [[ "$list_format" = "deb822" && "$check_lists_file" = *.list ]]; then
    printf '%s\n' "$branches" && return 0
  fi
  echo "Repository $ppa ($branches) already exists" && return 1
}

# Read enabled source-package components from the dedicated source files.
get_source_components() {
  local suite=$1 file targets components=
  shift
  for file in "$@"; do
    [[ -f "$file" ]] || continue
    grep -Fq deb-src "$file" || continue
    targets=$(apt-get -o Dir::Etc::sourcelist="$file" -o Dir::Etc::sourceparts=- indextargets --no-release-info \
      --format "\$(COMPONENT)" 'Identifier: Sources' "Release: $suite") || return 1
    components=$(merge_components "$components" "$targets")
  done
  printf '%s\n' "$components"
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

# Function to check if a PPA and its lists exist
check_lists() {
  local ppa=$1
  local primary=${2:-}
  local secondary=${3:-}
  local status_token=${4:-$primary}
  local match_file=
  check_lists_file=
  if [ -n "$primary" ]; then
    match_file=$(grep_sources -El -e "$primary" 2>/dev/null | head -n 1)
  fi
  if [ -z "$match_file" ] && [ -n "$secondary" ]; then
    local candidate
    candidate=$(grep_sources -El -e "$secondary" 2>/dev/null | head -n 1)
    if [ -n "$candidate" ] && { [ -z "$primary" ] || grep -Eq "$primary" "$candidate"; }; then
      match_file="$candidate"
    fi
  fi
  if [ -n "$match_file" ]; then
    local list_count
    list_count="$(sudo find /var/lib/apt/lists -type f -name "*${ppa/\//_}*" | wc -l)"
    if [ "$list_count" = "0" ]; then
      update_lists "$ppa" "$match_file" "$status_token"
    fi
    check_lists_file="$match_file"
    return 0
  fi
  return 1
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
  if [[ -n "$mirror_url" || -n "${options[key_url]:-}" ]]; then
    force=--force
    if [[ "${options[component_policy]:-merge}" = merge ]]; then
      branches=$(merge_components_from_file "$list_dir/$source" "$branches" --all) || return 1
    fi
  else
    IFS='|' read -r primary_pattern secondary_pattern <<< "$(get_repo_patterns "$list_format" "$ppa_url" "$package_dist" "$branches")"
    if check_lists "$ppa" "$primary_pattern" "$secondary_pattern" "${ppa_url}|${package_dist}|${branches}"; then
      previous=$check_lists_file
      branches=$(handle_existing_list "$ppa" "$list_format" "$branches") || { echo "$branches"; return 1; }
    fi
  fi

  local obsolete=()
  local active="$list_dir/$source" file source_components
  for file in "${@:8}" "$list_dir/${ppa/\//-}".{list,sources} "$list_dir/${source%.*}".{list,sources} "$previous"; do
    [[ "$file" = "$active" || ! -f "$file" && ! -L "$file" ]] || obsolete+=("$file")
  done
  source_components=$(get_source_components "$package_dist" "$active" "${obsolete[@]}") || return 1

  local stage key url index cached routes stamp="${RUNNER_TEMP:-/tmp}/os_lists_$source"
  stage=$(mktemp -d /tmp/setup-php-list.XXXXXXXX) || return 1
  trap 'rm -rf "$stage"' EXIT
  chmod 755 "$stage" || return 1
  key_file=${options[keyring]:-"$key_dir/${ppa/\//-}-keyring.gpg"}
  key="$stage/key.gpg"
  if [ -f "$key_source" ]; then key=$key_source; key_file=$key; fi
  add_key "$ppa" "$ppa_url" "$package_dist" "$key_source" "$key" "${options[key_mirror]:-}" || return 1

  if [[ -n "$force" && ${#obsolete[@]} -eq 0 && -s "$stamp" && ! "$key" -nt "$stamp" && -n "$(find "$stamp" -mtime -1 -print)" ]] &&
     { IFS= read -r cached && IFS= read -r index && IFS= read -r routes && cmp -s - "$list_dir/$source"; } < "$stamp" &&
     [[ -s "$index" && "$routes" = "$ppa_url|$mirror_url" && ( "$cached" = "$ppa_url" || "$cached" = "$mirror_url" ) ]]; then
    list_dir="$stage" write_list "$list_format" "$ppa" "$cached" "$package_dist" "$branches" "$key" "$by_hash_url" "$list_basename" || return 1
    if cmp -s "$stage/$source" "$list_dir/$source"; then
      if [[ -n "${options[refresh_on]:-}" && "${runner:-}" = "${options[refresh_on]}" ]]; then
        update_lists "$ppa" "$list_dir/$source" '' "${7:-}" || return 1
      fi
      return 0
    fi
  fi

  # Remove the old files before adding the repository. Restore them if APT rejects every candidate.
  local backup="$stage/previous" writing=
  mkdir -m 700 "$backup" || return 1
  trap 'if (( $? )); then
    [[ -z "$writing" ]] || sudo rm -f -- "$active"
    for file in "$backup"/*; do
      [[ ! -e "$file" && ! -L "$file" ]] || sudo mv -- "$file" "$list_dir/" || exit 1
    done
  fi
  rm -rf -- "$stage"' EXIT
  for file in "${obsolete[@]}" "$active"; do
    [[ ! -f "$file" && ! -L "$file" ]] || sudo mv -- "$file" "$backup/" || return 1
  done
  writing=1
  [[ -z "${options[key_url]:-}" ]] || rotated="$stage/rotated.gpg"
  for url in "${urls[@]}"; do
    list_dir="$stage" write_list "$list_format" "$ppa" "$url" "$package_dist" "$branches" "$key" "$by_hash_url" "$list_basename" || return 1
    sudo install -m 644 "$stage/$source" "$active" || return 1
    update_lists "$ppa" "$active" "${url}|${package_dist}|${branches}" "${7:-}" "$force" "$rotated" || continue
    if [[ -n "$force" ]]; then index=$(packages_index "$active") || continue; fi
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
  ppa=$1
  ppa_url=${2:-"$lpc_ppa/$ppa/ubuntu"}
  package_dist=${3:-"$VERSION_CODENAME"}
  branches=${4:-main}
  local list_format
  list_format="$(get_sources_format)"
  IFS='|' read -r primary_pattern secondary_pattern <<< "$(get_repo_patterns "$list_format" "$ppa_url" "$package_dist" "$branches")"
  local status_token
  status_token="${ppa_url}|${package_dist}|${branches}"
  check_lists "$ppa" "$primary_pattern" "$secondary_pattern" "$status_token" && printf '%s\n' "$check_lists_file"
}

# Function to check if ubuntu ppa is up
is_ubuntu_ppa_up() {
  [ -n "${1:-}" ] || return 1
  ppa=$1
  curl -s --connect-timeout 10 --max-time 10 --head --fail "$lpc_ppa/$ppa/ubuntu/dists/$VERSION_CODENAME/Release" > /dev/null
}

# A successful APT update can still omit Packages for a missing component.
packages_index() {
  local indexes index
  indexes=$(apt-get -o Dir::Etc::sourcelist="$1" -o Dir::Etc::sourceparts=- indextargets --format "\$(FILENAME)" 'Identifier: Packages') || return 1
  while IFS= read -r index; do
    if [ -s "$index" ]; then printf '%s\n' "$index"; return 0; fi
  done <<< "$indexes"
  return 1
}

# Find an enabled binary repository in either of its dedicated APT files.
find_repository_source() {
  local name=$1 suite=$2 branches=$3 file targets url component
  shift 3
  local urls=("$@")
  for file in "$list_dir/$name".{sources,list}; do
    [[ -s "$file" ]] || continue
    targets=$(apt-get -o Dir::Etc::sourcelist="$file" -o Dir::Etc::sourceparts=- indextargets --no-release-info \
      --format "\$(REPO_URI) \$(COMPONENT)" 'Identifier: Packages' "Release: $suite") || continue
    if (( $# == 0 )); then mapfile -t urls < <(cut -d ' ' -f1 <<< "$targets" | sort -u); fi
    for url in "${urls[@]}"; do
      for component in $branches; do
        grep -Fxq "${url%/}/ $component" <<< "$targets" || continue 2
      done
      printf '%s\n' "$file"
      return 0
    done
  done
  return 1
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
  if [[ "$operation" = check_list ]]; then
    local urls=("${archive[url]}" "${archive[mirror]:-}")
    [[ -z "$requested_url" ]] || urls=("$requested_url")
    find_repository_source "${archive[source_basename]}" "$suite" "$branches" "${urls[@]}"
    return
  elif [[ "$operation" = update_list ]]; then
    update_list "$repo" "$requested_url" "$suite" "$branches" archive "${archive[source_basename]:-}"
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
  local ppa=$1 ppa_url=${2:-"$lpc_ppa/$1/ubuntu"} suite=${3:-$VERSION_CODENAME} branches=${4:-main}
  local format list_path primary_pattern secondary_pattern lock_fd
  exec {lock_fd}<"$list_dir" && flock "$lock_fd" || return 1
  if [[ -n "${6:-}" ]]; then
    list_path=$(find_repository_source "$6" "$suite" "$branches" ${2:+"$2"}) || return 1
  else
    format=$(get_sources_format)
    list_path="$list_dir/${ppa%%/*}-$ID-${ppa#*/}-$suite.$(get_sources_extension "$format")"
    if [[ -n "${2:-}" || ! -s "$list_path" ]]; then
      [[ -n "${2:-}" || -z "${5:-}" ]] || return 1
      IFS='|' read -r primary_pattern secondary_pattern <<< "$(get_repo_patterns "$format" "$ppa_url" "$suite" "$branches")"
      list_path="$(grep_sources -El -e "$primary_pattern" 2>/dev/null | head -n 1)"
      [ -n "$list_path" ] || return 1
    fi
  fi
  update_lists "$ppa" "$list_path" '' "${5:-}"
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
