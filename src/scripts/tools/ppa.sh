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
    ${SUDO} apt-get update -o Dir::Etc::sourcelist="$list" -o Dir::Etc::sourceparts="-" -o APT::Get::List-Cleanup="0" "${@:2}"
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
  local list=
  local status_file=/tmp/os_lists
  if [[ -n "$ppa" && -n "$ppa_search" ]]; then
    if [ -f "$ppa_search" ]; then
      list="$ppa_search"
    else
      list="$(grep_sources -El -e "$ppa_search" 2>/dev/null | head -n 1)"
    fi
    [ -n "$list" ] || return 1
    status_file="/tmp/os_lists_refresh_${list##*/}"
    [[ "${runner:-}" != self-hosted ]] && cmp -s "$list" "$status_file" && return 0
    local output rc
    output=$(LC_ALL=C update_lists_helper "$list" -o APT::Update::Error-Mode=any 2>&1) || {
      rc=$?
      [[ "${3:-}" = --on-missing-key && "$output" =~ $missing_key ]] || return "$rc"
      "$4" "$ppa" "$list" "${BASH_REMATCH[2]}" || return 1
    }
    [[ "${runner:-}" = self-hosted ]] || cp "$list" "$status_file"
    return
  elif [ -e "$list_file" ] && grep -Eq '^deb |^Types: *deb' "$list_file"; then
    list="$list_file"
  fi
  if [ ! -e "$status_file" ]; then
    update_lists_helper "$list" >/dev/null 2>&1
    echo '' | tee "$status_file" >/dev/null 2>&1
  fi
}

# Determine whether deb822 sources are the default on this system.
get_sources_format() {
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
  if [ -z "$merged" ] || [ "$merged" = "$current" ]; then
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
  local ppa=$1 ppa_url=$2 package_dist=$3 key_source=$4 key_file=$5
  local mirror=${6:-} signer=${7:-} fingerprint sks_params
  local key_urls=("$key_source")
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

# Function to write a list file.
write_list() {
  local type=$1
  local ppa=$2
  local url=$3
  local suite=$4
  local components=$5
  local key_file=$6
  local list_basename="${ppa%%/*}"-"$ID"-"${ppa#*/}"-"$suite"
  local arch list dest by_hash=
  arch="$(dpkg --print-architecture)"
  case "${url%/}" in
    "$ppa_sp/sury"|"$ppa_sp/apache2") by_hash=' by-hash=force' ;;
  esac
  dest="$list_dir/$list_basename.$(get_sources_extension "$type")"
  for list in "$list_dir/${ppa/\//-}".{list,sources} "$list_dir/$list_basename".{list,sources}; do
    [[ "$list" = "$dest" ]] || remove_list_entry "$list" "$url" || return 1
  done
  preserve_list "$dest" "$url" || return 1
  if [ "$type" = "deb822" ]; then
    {
      printf '%s\n' "Types: deb" "URIs: $url" "Suites: $suite" "Components: $components" "Architectures: $arch" "Signed-By: $key_file"
      if [ -n "$by_hash" ]; then printf '%s\n' 'By-Hash: force'; fi
    } | sudo tee "$dest" >/dev/null
  else
    echo "deb [arch=$arch signed-by=$key_file$by_hash] $url $suite $components" | sudo tee "$dest" >/dev/null 2>&1
  fi
}

# Function to check if a PPA and its lists exist
check_lists() {
  local ppa=$1
  local pattern=${2:-${3:-}}
  local match_file=
  check_lists_file=
  if [ -n "$pattern" ]; then
    match_file=$(grep_sources -El -e "$pattern" 2>/dev/null | head -n 1)
  fi
  if [ -n "$match_file" ]; then
    check_lists_file="$match_file"
    [[ "${4:-}" != --lookup-only ]] || return 0
    local list_count
    list_count="$(sudo find /var/lib/apt/lists -type f -name "*${ppa/\//_}*" | wc -l)"
    if [ "$list_count" = "0" ]; then
      update_lists "$ppa" "$match_file"
    fi
    return 0
  fi
  return 1
}

# Function to add a sources list.
add_list() {
  local ppa=${1-$default_ppa}
  ppa_url=${2:-"$lpc_ppa/$ppa/ubuntu"}
  key_source=${3:-}
  package_dist=${4:-"$VERSION_CODENAME"}
  branches=${5:-main}
  local list_format
  local list_extension
  local resolved_branches
  local list_path=
  list_format="$(get_sources_format)"
  list_extension="$(get_sources_extension "$list_format")"
  IFS='|' read -r primary_pattern secondary_pattern <<< "$(get_repo_patterns "$list_format" "$ppa_url" "$package_dist" "$branches")"
  if check_lists "$ppa" "$primary_pattern" "$secondary_pattern" "${8:-}"; then
    list_path="$check_lists_file"
    if resolved_branches="$(handle_existing_list "$ppa" "$list_format" "$branches")"; then
      branches="$resolved_branches"
    else
      [ -n "$resolved_branches" ] && echo "$resolved_branches" && return 1
    fi
    check_lists_file=
  fi
  [ -e "$key_source" ] && key_file=$key_source || key_file="$key_dir"/"${ppa/\//-}"-keyring.gpg
  add_key "$ppa" "$ppa_url" "$package_dist" "$key_source" "$key_file" "${6:-}" || return 1
  [[ -z "$list_path" ]] || remove_list_entry "$list_path" "$ppa_url" || return 1
  write_list "$list_format" "$ppa" "$ppa_url" "$package_dist" "$branches" "$key_file" || return 1
  list_path="$list_dir"/"${ppa%%/*}"-"$ID"-"${ppa#*/}"-"$package_dist"."$list_extension"
  # A caller requesting an index needs a successful refresh, even if APT has cached lists.
  if [ -n "${7:-}" ]; then
    update_lists_helper "$list_path" -o APT::Update::Error-Mode=any || return 1
    local index indexes
    indexes=$(apt-get -o Dir::Etc::sourcelist="$list_path" -o Dir::Etc::sourceparts=- indextargets --format '$(FILENAME)' 'Identifier: Packages') || return 1
    while IFS= read -r index; do
      [ -s "$index" ] || continue
      printf '%s\n' "$index" > "$7"
      return
    done <<< "$indexes"
    return 1
  fi
  update_lists "$ppa" "$list_path"
  . /etc/os-release
  return 0;
}

# Function to check if a PPA exists
check_ppa() {
  ppa=$1
  ppa_url=${2:-"$lpc_ppa/$ppa/ubuntu"}
  package_dist=${3:-"$VERSION_CODENAME"}
  branches=${4:-main}
  local list_format
  list_format="$(get_sources_format)"
  IFS='|' read -r primary_pattern secondary_pattern <<< "$(get_repo_patterns "$list_format" "$ppa_url" "$package_dist" "$branches")"
  check_lists "$ppa" "$primary_pattern" "$secondary_pattern" || return 1
}

# Filter a deb822 file one stanza at a time, preserving comments, spacing and line endings.
filter_deb822_uris() {
  local target_pattern=$1 line stanza='' in_uris=false removed=false kept=false
  local prefix rest entry uri indent word='^([[:blank:]]*)([^[:space:]]+)[[:blank:]]*'
  local -a lines
  mapfile lines || return 1
  # The empty line also flushes a final stanza without a trailing newline.
  for line in "${lines[@]}" ''; do
    if [[ "$line" =~ ^[[:space:]]*$ ]]; then
      if ! "$removed" || "$kept"; then
        printf '%s' "$stanza" "$line" || return 1
      fi
      stanza='' in_uris=false removed=false kept=false
      continue
    fi

    case "${line,,}" in
      uris:*) in_uris=true; prefix="${line%%:*}:" ;;
      [[:blank:]]*) prefix='' ;;  # Continuation of the current field.
      '#'*) stanza+="$line"; continue ;;
      *) in_uris=false ;;
    esac
    if "$in_uris"; then
      rest=${line#"$prefix"}
      line=$prefix
      # Keep each surviving URI with its original whitespace.
      while [[ "$rest" =~ $word ]]; do
        entry=${BASH_REMATCH[0]}
        indent=${BASH_REMATCH[1]}
        uri=${BASH_REMATCH[2]}
        rest=${rest#"$entry"}
        if [[ "$uri" =~ $target_pattern ]]; then
          removed=true
          line+="$indent"
        else
          kept=true
          line+="$entry"
        fi
      done
      line+="$rest"
      [[ "$line" =~ ^[[:space:]]*$ ]] && continue
    fi
    stanza+="$line"
  done
}

# Replace the symlink target only after the complete filtered file is ready.
remove_deb822_uri() (
  local path temp
  path=$(realpath -- "$1") || return 1
  temp=$(sudo mktemp "$path.XXXXXXXX") || return 1
  trap 'sudo rm -f -- "$temp"' EXIT
  filter_deb822_uris "$2" < "$path" | sudo tee "$temp" >/dev/null
  (( PIPESTATUS[0] == 0 && PIPESTATUS[1] == 0 )) || return 1
  sudo cp --attributes-only --preserve=mode,ownership -- "$path" "$temp" && sudo mv -fT -- "$temp" "$path"
)

# Remove matching entries from one APT file and invalidate its cached refresh.
remove_list_entry() {
  local list=$1 ppa_url=$2 uri
  [[ -f "$list" ]] && grep -Fq -- "${ppa_url%/}" "$list" || return 0
  uri=$(escape_regex "${ppa_url%/}")
  [[ "$ppa_url" != //* ]] || uri="https?:$uri"
  if [[ "$list" = *.sources ]]; then
    remove_deb822_uri "$list" "^$uri/*$" || return 1
  else
    sudo sed --follow-symlinks -Ei "/^[[:blank:]]*deb(-src)?[[:blank:]]+(\\[[^]]*\\][[:blank:]]+)?$uri\\/*([[:space:]]|$)/d" "$list" || return 1
  fi
  grep -q '[^[:space:]]' "$list" || sudo rm -f -- "$list" || return 1
  sudo rm -f -- "/tmp/os_lists_refresh_${list##*/}" "${RUNNER_TEMP:-/tmp}/os_lists_${list##*/}" || return 1
}

# Keep any other entries at an active sibling path before publishing a managed source.
preserve_list() {
  local list=$1 url saved stamp="${RUNNER_TEMP:-/tmp}/os_lists_${1##*/}"
  [[ -e "$list" || -L "$list" ]] || return 0
  if [[ -f "$stamp" ]] && tail -n +4 "$stamp" | cmp -s - "$list"; then
    sudo rm -f -- "$list"
    return
  fi
  shift
  for url in "$@"; do remove_list_entry "$list" "$url" || return 1; done
  [[ -e "$list" || -L "$list" ]] || return 0
  saved=$(sudo mktemp --suffix=".${list##*.}" "${list%.*}.XXXXXXXX") && sudo mv -fT -- "$list" "$saved"
}

# Function to remove a PPA.
remove_list() {
  local ppa=${1-$default_ppa} list ppa_url
  local -a ppa_urls
  [ -n "$2" ] && ppa_urls=("$2") || ppa_urls=("$lp_ppa/$ppa/ubuntu" "$lpc_ppa/$ppa/ubuntu")
  for ppa_url in "${ppa_urls[@]}"; do
    while IFS= read -r -d '' list; do
      remove_list_entry "$list" "$ppa_url" || return 1
    done < <(grep_sources -FlZ --exclude="${3:-}" -e "${ppa_url%/}")
  done
  [[ ! -e "$key_dir/${ppa/\//-}-keyring" ]] || sudo rm -f "$key_dir/${ppa/\//-}-keyring"
}

# Function to check if ubuntu ppa is up
is_ubuntu_ppa_up() {
  ppa=${1:-$default_ppa}
  curl -s --connect-timeout 10 --max-time 10 --head --fail "$lpc_ppa/$ppa/ubuntu/dists/$VERSION_CODENAME/Release" > /dev/null
}

# Remove sources from caches that still have the old Launchpad mirrors.
remove_legacy_mirrors() {
  local ppa old_ppa old_sp
  for ppa in ondrej/php ondrej/apache2; do
    old_ppa="//${ppa_sp#*://}/$ppa/ubuntu"
    old_sp="//${sp#*://}/$ppa/ubuntu"
    if grep_sources -Fq -e "$old_ppa" -e "$old_sp"; then
      remove_list "$ppa" "$old_ppa" && remove_list "$ppa" "$old_sp" || return 1
    fi
  done
}

# Function to add the Sury mirror.
add_ppa_sp_mirror() {
  local ppa=$1 name=${1##*/} url="$ppa_sp/sury"
  [[ "$ppa" =~ $mirrored_ppas ]] || return 1
  [ "$name" != apache2 ] || url="$ppa_sp/apache2"
  local key_mirror="$ppa_sp/keys/sury/$name.gpg"
  remove_list "$ppa" || true
  remove_legacy_mirrors || return 1
  [ "${debug:?}" = "debug" ] && add_list "sp/$name" "$url" "$url/apt.gpg" "$VERSION_CODENAME" "main/debug" "$key_mirror"
  add_list "sp/$name" "$url" "$url/apt.gpg" "$VERSION_CODENAME" main "$key_mirror"
}

# Add a signed archive, using the mirror if APT cannot load a Packages index.
# Arguments: [--keyring path primary-key-url mirror-key-url] list ID, primary URL, mirror URL, keyring, suite, components, optional source URLs to replace.
add_list_with_fallback() (
  local managed_key='' key_url='' key_mirror=''
  if [[ "$1" = --keyring ]]; then
    managed_key=$2 key_url=$3 key_mirror=$4
    shift 4
  fi
  local ppa=$1 primary=$2 mirror=$3 key=$4 suite=${5:-$VERSION_CODENAME} components=${6:-main}
  local repo=${ppa_sources[$ID/$ppa]:-$ppa} source stamp request cached_request cached_key index
  local stage='' old_url
  [[ -s "$key" || -n "$managed_key" ]] || return 1
  sources_format="$(get_sources_format)"
  source="${repo%%/*}-$ID-${repo#*/}-$suite.$(get_sources_extension "$sources_format")"
  stamp="${RUNNER_TEMP:-/tmp}/os_lists_$source"
  printf -v request '%q ' "$primary" "$mirror" "$components" "${@:7}"
  if [[ -s "$list_dir/$source" && -s "$stamp" && ! "$key" -nt "$stamp" ]] &&
     [[ -n "$(find "$stamp" -mtime -1 -print)" ]] &&
     { IFS= read -r cached_request && IFS= read -r index && IFS= read -r cached_key && cmp -s - "$list_dir/$source"; } < "$stamp" &&
     [[ "$cached_request" = "$request" && "$cached_key" = "$key" && -s "$index" ]] &&
     { [[ "${require_mirror_by_hash:-}" != true ]] || ! grep -Fq "${mirror%/}" "$list_dir/$source" ||
       grep -Eq '^By-Hash: force$| by-hash=force( |])' "$list_dir/$source"; }; then
    # A cache can restore another source file after this archive was selected.
    (( $# > 6 )) && grep_sources -qF --exclude="$source" -f <(printf '%s\n' "${@:7}") || return 0
  else
    stage=$(mktemp -d /tmp/setup-php-list.XXXXXXXX) || return 1
    trap 'rm -rf "$stage"' EXIT
    chmod 755 "$stage" || return 1
    if [[ -z "$key" ]]; then
      key="$stage/initial.gpg"
      add_key "$repo" "$primary" "$suite" "$key_url" "$key" "$key_mirror" || return 1
    fi
    local url attempt_key output signer='' candidate="$stage/rotated.gpg"
    for url in "$primary" "$mirror"; do
      for attempt_key in "$key" "$candidate"; do
        if [[ "$attempt_key" = "$candidate" ]]; then
          [[ -n "$key_url" && "$output" =~ $missing_key ]] || break
          if [[ "$signer" != "${BASH_REMATCH[2]}" ]]; then
            signer=${BASH_REMATCH[2]}
            rm -f "$candidate" || return 1
            add_key "$repo" "$primary" "$suite" "$key_url" "$candidate" "$key_mirror" "$signer" || break
          fi
          [ -s "$candidate" ] || break
          rm -f "$stage/$source" || return 1
        fi
        if output=$(list_dir="$stage" add_list "$repo" "$url" "$attempt_key" "$suite" "$components" '' "$stage/index" 2>&1); then
          [[ -z "$output" ]] || printf '%s\n' "$output"
          key=$attempt_key
          break 2
        fi
        printf '%s\n' "$output" >&2
      done
    done
    [ -s "$stage/index" ] || return 1
  fi
  for old_url in "${@:7}"; do
    remove_list "$ppa" "$old_url" "$source" || return 1
  done
  [ -n "$stage" ] || return 0
  sudo rm -f "/tmp/os_lists_refresh_$source" || return 1
  if [[ "$key" = "$stage/"* ]]; then
    list_with_key "$stage/$source" "$managed_key" > "$stage/publish" && mv -f "$stage/publish" "$stage/$source" || return 1
    add_key "$repo" "$primary" "$suite" "$key" "$managed_key" || return 1
    key=$managed_key
  fi
  preserve_list "$list_dir/$source" "$primary" "$mirror" "${@:7}" || return 1
  sudo install -m 644 "$stage/$source" "$list_dir/$source" || return 1
  { printf '%s\n' "$request" && cat "$stage/index" && printf '%s\n' "$key" && cat "$stage/$source"; } > "$stage/stamp" && mv -fT "$stage/stamp" "$stamp"
)

# Function to add a PPA.
add_ppa() {
  set_base_version
  ppa=${1:-$default_ppa}
  if [[ "$ID ${ID_LIKE:-}" =~ ubuntu|debian && "$ppa" =~ $mirrored_ppas ]]; then
    remove_legacy_mirrors || return 1
    local components=main name=${ppa##*/} primary="$sury/${ppa##*/}/" key_mirror="$ppa_sp/keys/sury/${ppa##*/}.gpg"
    if [[ "$name" = php && "$ID ${ID_LIKE:-}" != *ubuntu* ]]; then
      [ "${debug:?}" != debug ] || components="main/debug main"
      add_list "$ppa" "$primary" "${primary}apt.gpg" "$VERSION_CODENAME" "$components" "$key_mirror" '' --lookup-only ||
        { [ -n "$check_lists_file" ] && update_lists "$ppa" "$check_lists_file" --on-missing-key retry_sury_update; }
    else
      local mirror="$ppa_sp/sury/" managed_key="$key_dir/sury-$name-keyring.gpg" key=
      local -a curl_opts=("${curl_opts[@]}" --connect-timeout 5 --max-time 15)
      if [ "$name" = apache2 ]; then
        mirror="$ppa_sp/apache2/"
        [ "${debug:-}" != debug ] || components="main/debug main"
      fi
      local require_mirror_by_hash=true
      local -a options=("$VERSION_CODENAME" "$components" "//${lp_ppa#*://}/$ppa/ubuntu" "//${lpc_ppa#*://}/$ppa/ubuntu"
                        "${primary%/}" "${mirror%/}")
      [ "$name" != php ] || options+=(mirror+file:/etc/apt/setup-php-sury-mirrors.txt)
      local packaged_key="$key_dir/debsuryorg-archive-keyring.gpg"
      if is_gpg_keyring "$managed_key"; then
        key="$managed_key"
      elif is_gpg_keyring "$packaged_key"; then
        key="$packaged_key"
      fi
      LC_ALL=C add_list_with_fallback --keyring "$managed_key" "${primary}apt.gpg" "$key_mirror" "$ppa" "$primary" "$mirror" "$key" "${options[@]}"
    fi
  else
    add_list "$ppa"
  fi
  exit_code="$?"
  . /etc/os-release
  return $exit_code
}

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

# Retry just the selected Sury source after APT reports a missing signer.
retry_sury_update() (
  local ppa=$1 list=$2 signer=$3 name=${1##*/} selected stage
  [[ "$ppa" =~ $mirrored_ppas ]] || return 1
  local primary="$sury/$name/" mirror="$ppa_sp/sury/" key="$key_dir/sury-$name-keyring.gpg"
  [ "$name" != apache2 ] || mirror="$ppa_sp/apache2/"
  selected=$(apt-get -o Dir::Etc::sourcelist="$list" -o Dir::Etc::sourceparts=- indextargets \
    --no-release-info --format '$(REPO_URI)' | sort -u) || return 1
  [[ "${selected%/}" = "${primary%/}" || "${selected%/}" = "${mirror%/}" ]] || return 1

  local source=${list##*/} request index old_key
  local stamp="${RUNNER_TEMP:-/tmp}/os_lists_$source"
  local -a curl_opts=("${curl_opts[@]}" --connect-timeout 5 --max-time 15)
  stage=$(mktemp -d /tmp/setup-php-key.XXXXXXXX) || return 1
  trap 'if (( $? != 0 )); then rm -f -- "$stamp"; fi; rm -rf "$stage"' EXIT
  # APT's signature verifier runs as an unprivileged user.
  chmod 755 "$stage" || return 1
  list_with_key "$list" "$stage/key.gpg" > "$stage/$source" || return 1
  add_key "sury/$name" "$primary" "$VERSION_CODENAME" "${primary}apt.gpg" "$stage/key.gpg" "$ppa_sp/keys/sury/$name.gpg" "$signer" || return 1
  update_lists_helper "$stage/$source" -o APT::Update::Error-Mode=any || return 1

  list_with_key "$list" "$key" > "$stage/$source" || return 1
  add_key "sury/$name" "$primary" "$VERSION_CODENAME" "$stage/key.gpg" "$key" || return 1
  if [[ -s "$stamp" ]] && { IFS= read -r request && IFS= read -r index && IFS= read -r old_key && [[ -n "$old_key" ]] && cmp -s - "$list"; } < "$stamp"; then
    { printf '%s\n' "$request" "$index" "$key" && cat "$stage/$source"; } > "$stage/stamp" || return 1
  fi
  sudo install -m 644 "$stage/$source" "$list" || return 1
  [[ ! -f "$stage/stamp" ]] || mv -fT "$stage/stamp" "$stamp"
)

# Function to update a PPA.
update_ppa() {
  set_base_version
  ppa=${1:-$default_ppa}
  ppa_url=${2:-"$lpc_ppa/$ppa/ubuntu"}
  package_dist=${4:-"$VERSION_CODENAME"}
  branches=${5:-main}
  local list_format
  list_format="$(get_sources_format)"
  local repo=${ppa_sources[$ID/$ppa]:-$ppa}
  local list_path
  list_path="$list_dir/${repo%%/*}-$ID-${repo#*/}-$package_dist.$(get_sources_extension "$list_format")"
  if [[ -n "${2:-}" || ! -s "$list_path" ]]; then
    IFS='|' read -r primary_pattern secondary_pattern <<< "$(get_repo_patterns "$list_format" "$ppa_url" "$package_dist" "$branches")"
    list_path="$(grep_sources -El -e "$primary_pattern" 2>/dev/null | head -n 1)"
    [ -n "$list_path" ] || return 1
  fi
  local rc=0
  update_lists "$ppa" "$list_path" --on-missing-key retry_sury_update || rc=$?
  . /etc/os-release
  return "$rc"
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
lp_ppa='http://ppa.launchpad.net'
lpc_ppa='https://ppa.launchpadcontent.net'
key_dir='/usr/share/keyrings'
dist_info_dir='/usr/share/distro-info'
sury='https://packages.sury.org'
ppa_sp='https://ppa.setup-php.com'
sp='https://setup-php.com'
default_ppa='ondrej/php'
missing_key='(NO_PUBKEY|Missing key) ([[:xdigit:]]{16,64})'
mirrored_ppas='^ondrej/(apache2|php)$'
declare -A ppa_sources=([ubuntu/ondrej/php]=setup-php/sury [ubuntu/ondrej/apache2]=setup-php/sury-apache2 [debian/ondrej/apache2]=setup-php/sury-apache2)
sks=(
  'https://keyserver.ubuntu.com'
  'https://pgp.mit.edu'
  'https://keys.openpgp.org'
)
