# shellcheck shell=bash

# Derivatives can use a different codename from their Ubuntu or Debian base.
set_base_version() {
  [[ "$ID" =~ ^(ubuntu|debian)$ ]] && return
  if [[ "${ID_LIKE:-}" = *ubuntu* ]]; then
    ID=ubuntu
    VERSION_CODENAME=${UBUNTU_CODENAME:-$(sed -n 's/^DISTRIB_CODENAME=//p' /etc/upstream-release/lsb-release 2>/dev/null)}
  else
    ID=debian
    VERSION_CODENAME=${DEBIAN_CODENAME:-}
  fi
  if [[ -z "$VERSION_CODENAME" ]]; then
    VERSION_CODENAME=$(apt-get indextargets --no-release-info --format "\$(RELEASE) \$(REPO_URI)" |
      awk -v id="$ID" 'index($2, id) {sub(/-.*/, "", $1); print $1; exit}')
  fi
  [[ -n "$VERSION_CODENAME" ]]
}

# Refresh only the distribution archive when retrying a package installation.
update_lists() {
  local list="$list_dir/$ID.sources"
  [[ -s "$list" ]] || list="${list_dir%/*}/sources.list"
  if [[ -s "$list" ]] && grep -Eq '^deb |^Types: *deb' "$list"; then
    sudo apt-get update -o Dir::Etc::sourcelist="$list" -o Dir::Etc::sourceparts=- -o APT::Get::List-Cleanup=0 -o APT::Update::Error-Mode=any
  else
    sudo apt-get update
  fi
}

# Function to merge two components strings.
merge_components() {
  local out=() t
  for t in $1 $2; do [[ $t && " ${out[*]} " != *" $t "* ]] && out+=("$t"); done
  printf '%s\n' "${out[*]}"
}

# Split a mixed deb822 stanza without changing its signing or architecture options.
write_stanza() {
  awk -v url="$2" -v suite="$3" '
    function replace_field(record, field, value) {
      if (!match(tolower(record), "(^|\n)" tolower(field) ":[^\n]*(\n[ \t][^\n]*)*")) exit 1
      return substr(record, 1, RSTART-1) (RSTART == 1 ? "" : "\n") field ": " value substr(record, RSTART+RLENGTH)
    }
    BEGIN { RS=""; ORS="\n\n" }
    { print replace_field(replace_field($0, "URIs", url), "Suites", suite) }
  ' "$1"
}

# Ask APT about each line or stanza separately. Reading the entire file at
# once hides duplicate entries and can fail on conflicting Signed-By values.
stage_source_removal() {
  local file=$1 name=${1//\//_} entry targets url suite type component dest pair
  local matched='' old='' parts="$stage/entries"
  local -A pairs=()
  local keep="$stage/$name.keep" selected="$stage/current/$name"
  : > "$keep" || return 1
  awk -v dir="$parts" -v format="${file##*.}" '
    BEGIN { if (format == "sources") { RS="\r?\n([ \t]*\r?\n)+"; ORS="\n\n" } }
    { path=sprintf("%s/%08d.%s",dir,NR,format); print > path; close(path) }
  ' "$file" || return 1
  for entry in "$parts"/*; do
    if ! grep -Fq "${patterns[@]}" "$entry"; then
      cat "$entry" >> "$keep" || return 1
      continue
    fi
    targets=$(apt-get -o Dir::Etc::sourcelist="$entry" -o Dir::Etc::sourceparts=- indextargets --no-release-info \
      --format "\$(REPO_URI) \$(RELEASE) \$(IDENTIFIER) \$(COMPONENT)") || return 1
    pairs=()
    dest=$keep
    while read -r url suite type component; do
      [[ -n "$url" ]] || continue
      url=${url%/}
      dest=$keep
      if [[ "$suite" = "$package_dist" && " $aliases " = *" ${url#*://} "* ]]; then
        dest='' old=1
        [[ "$type" != Sources ]] || migrate_sources=1
      elif [[ "$suite" = "$package_dist" && " $repositories " = *" $url "* ]]; then
        dest=$selected
        if [[ "$type" = Packages ]]; then
          check_lists_file=${check_lists_file:-$file}
          components=$(merge_components "$components" "$component")
        fi
      fi
      pairs["$url $suite"]=$dest
      [[ "$dest" != "$keep" ]] || continue
      matched=1
      [[ "$type" != Sources ]] || source_components=$(merge_components "$source_components" "$component")
    done <<< "$targets"
    if (( ${#pairs[@]} <= 1 )); then
      if [[ -n "$dest" ]]; then cat "$entry" >> "$dest" || return 1; fi
    else
      for pair in "${!pairs[@]}"; do
        [[ -n "${pairs[$pair]}" ]] || continue
        write_stanza "$entry" "${pair% *}" "${pair##* }" >> "${pairs[$pair]}" || return 1
      done
    fi
  done
  rm -f "${parts:?}"/* || return 1
  [[ -z "$matched" ]] || files+=("$file")
  [[ -z "$old" ]] || retired+=("$file")
}

# Normalize vendor keys to ASCII for deb822 Signed-By. Only APT can accept
# a candidate, and its key is installed with the source in a single file.
add_key() {
  local url keys input
  local -a curl_opts=("${curl_opts[@]}" --connect-timeout 5 --max-time 15)
  while (( ${#key_urls[@]} )); do
    url=${key_urls[0]}
    key_urls=("${key_urls[@]:1}")
    [[ -n "$url" ]] || continue
    input=$url
    if [[ ! -f "$input" ]]; then
      input="$stage/download"
      (get -q -n "$input" "$url") || continue
    fi
    gpg --batch --homedir "$stage/gpg" --armor --import-options import-minimal,import-export \
      --import "$input" > "$stage/key.asc" 2>/dev/null || continue
    [[ -s "$stage/key.asc" ]] || continue
    # During rotation, match the missing signer reported by APT.
    if [[ -n "$signer" ]]; then
      keys=$(gpg --batch --homedir "$stage/gpg" --with-colons --show-keys "$stage/key.asc" 2>/dev/null) || continue
      awk -F: -v signer="$signer" '$1 == "fpr" && $10 ~ (signer "$") {found=1} END {exit !found}' <<< "$keys" || continue
    fi
    return 0
  done
  return 1
}

write_list() {
  local url=$1 types=${2:-deb} components=${3:-$branches}
  [[ "$source_components" != "$branches" ]] || types='deb deb-src'
  cat <<EOF
Types: $types
URIs: $url
Suites: $package_dist
Components: $components
Architectures: $arch
EOF
  if [[ "$url" = "$mirror_url" && -n "${options[mirror_by_hash]:-}" ]]; then echo "By-Hash: ${options[mirror_by_hash]}"; fi
  if [[ -s "$stage/key.asc" ]]; then
    echo 'Signed-By:'
    sed -e 's/^$/./' -e 's/^/ /' "$stage/key.asc"
  else
    echo "Signed-By: ${options[keyring]}"
  fi
  echo
  if [[ "$types" = deb && -n "$source_components" ]]; then write_list "$url" deb-src "$source_components"; fi
}

# A successful APT update can still omit Packages for a missing component.
packages_index() {
  local indexes component index
  local -A available=()
  indexes=$(apt-get "${scope[@]}" indextargets --format "\$(COMPONENT) \$(FILENAME)" 'Identifier: Packages' "Release: $package_dist" "Architecture: $arch") || return 1
  while read -r component index; do
    [[ -s "$index" ]] && available[$component]=$index
  done <<< "$indexes"
  for component in $branches; do
    [[ -n "${available[$component]:-}" ]] || return 1
  done
}

# Validate the staged source before changing any system files.
update_list() {
  local output
  signer='' retry_key=''
  if ! output=$(LC_ALL=C sudo apt-get "${scope[@]}" update -o APT::Get::List-Cleanup=0 -o APT::Update::Error-Mode=any 2>&1); then
    printf '%s\n' "$output" >&2
    if [[ "$output" =~ (NO_PUBKEY|EXPKEYSIG|Missing\ key)\ ([[:xdigit:]]{16,64}) ]]; then
      signer=${BASH_REMATCH[2]}
      retry_key=1
    elif [[ "$output" = *'Failed to parse keyring'* ]]; then
      # sqv cannot report a signer when the keyring is missing or damaged.
      retry_key=1
    fi
    return 1
  fi
  packages_index
}

# Preserve the old sources until every file has been installed successfully.
install_lists() (
  local active=$1 replacement=$2 file keep current dest i
  local saved=()
  shift 2
  mkdir -m 700 "$stage/previous" || return 1
  trap 'if (( $? )); then
    for i in "${!saved[@]}"; do
      sudo mv -f -- "$stage/previous/$i" "${saved[i]}" || exit 1
    done
  fi' EXIT
  for file in "$@"; do
    keep="$stage/${file//\//_}.keep"
    current="$stage/current/${file//\//_}"
    # When only retiring aliases, retain the working repository too.
    if [[ -z "$active" && -s "$current" ]]; then cat "$current" >> "$keep" || return 1; fi
    dest=$file
    if [[ -s "$keep" ]]; then dest=$(readlink -f "$file") || return 1; fi
    sudo mv -- "$dest" "$stage/previous/${#saved[@]}" || return 1
    saved+=("$dest")
    [[ ! -s "$keep" ]] || sudo install -m 644 "$keep" "$dest" || return 1
  done
  [[ -z "$active" ]] || sudo install -m 644 "$replacement" "$active"
)

# Reuse a verified source only while its configuration and package indexes match.
reuse_list() {
  local scope=(-o Dir::Etc::sourcelist=- -o Dir::Etc::sourceparts="$stage/current")
  if [[ -n "$mirrors" && ! -s "$mirrors" ]] && grep -Fq "$mirrors" "$stage/current"/*; then return 1; fi
  # External keyrings can change independently of the source file.
  if [[ -z "$stamp" ]] || ! grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$stage/current"/*; then
    update_list
    return
  fi
  if [[ -s "$stamp" ]] && cat "$stage/current"/* | cmp -s - "$stamp" && packages_index; then return 0; fi
  update_list && cat "$stage/current"/* > "$stamp"
}

# Find active entries by repository URL, including aliases in arbitrary files.
check_lists() {
  local file url patterns=() aliases=${options[aliases]:-}
  local repositories="$ppa_url ${mirror_url%/} ${options[alternate]:-} ${mirrors:+mirror+file:$mirrors mirror+copy:$mirrors}"
  # Retire the old transport on Ubuntu, where the system archive uses mirror+file.
  if [[ -n "$mirrors" && -n "$mirror_url" ]]; then aliases+=" mirror+file:$mirrors"; fi
  for url in $repositories $aliases; do patterns+=(-e "$url"); done
  for file in "${list_dir%/*}/sources.list" "$list_dir"/*.{list,sources}; do
    [[ -f "$file" && "${file##*/}" =~ ^[a-zA-Z0-9_.-]+$ ]] || continue
    grep -Fq "${patterns[@]}" "$file" || continue
    stage_source_removal "$file" || return 1
  done
}

# Never overwrite an unrelated file, even if it uses our preferred name.
list_destination() {
  local file keep
  for file in "$list_dir/$1.sources" "$list_dir/setup-php-$1.sources"; do
    keep="$stage/${file//\//_}.keep"
    if [[ ! -e "$file" && ! -L "$file" || ( -f "$keep" && ! -s "$keep" ) ]]; then
      echo "$file"
      return 0
    fi
  done
  return 1
}

# APT handles package fallback. Retry indexes separately so By-Hash can
# be forced on the mirror without forcing it on the primary archive.
configure_mirrors() {
  [[ -n "$mirror_url" ]] || return 0
  if [[ -n "$mirrors" && -z "$check_lists_file" ]]; then
    printf '%s/\tpriority:1\n%s\tpriority:2 type:deb\n' "$ppa_url" "$mirror_url" > "$stage/mirrors" || return 1
    if [[ ! -e "$mirrors" && ! -L "$mirrors" ]]; then
      sudo install -m 644 "$stage/mirrors" "$mirrors" || return 1
      created_mirrors=1
    fi
    # Keep Sury downloads separate from Ubuntu's mirror+file queue on Jammy.
    if cmp -s "$stage/mirrors" "$mirrors"; then urls=("mirror+copy:$mirrors"); fi
  fi
  urls+=("$mirror_url")
}

# Test each candidate in isolation, retrying once if APT reports a missing key.
configure_repository() {
  local active url candidate="$stage/$name.sources" urls=("$ppa_url/")
  local key_urls=("$1" "${options[key_mirror]:-}")
  local scope=(-o Dir::Etc::sourcelist="$candidate" -o Dir::Etc::sourceparts=-)
  active=$(list_destination "$name") || return 1
  configure_mirrors || return 1
  if [[ -n "$retry_key" || ! -s "${options[keyring]:-}" ]]; then add_key || return 1; fi
  for url in "${urls[@]}"; do
    write_list "$url" > "$candidate" || return 1
    if ! update_list; then
      [[ -n "$retry_key" ]] || continue
      add_key && write_list "$url" > "$candidate" || return 1
      update_list || continue
    fi
    install_lists "$active" "$candidate" "${files[@]}" || return 1
    [[ -z "$stamp" ]] || cp "$candidate" "$stamp"
    return 0
  done
  return 1
}

# Add or reuse a vendor repository. Keep discovery, validation and replacement
# under one lock so parallel extension installs see the same source files.
add_list() (
  local ppa=$1 ppa_url=${2%/} package_dist=${4:-$VERSION_CODENAME} branches=${5:-main} mirror_url=${6:-}
  [[ -n "$ppa_url" && -n "$package_dist" ]] || return 1
  # shellcheck disable=SC2034 # Fallback array for the options nameref.
  local -A defaults=()
  local -n options=${7:-defaults}
  local name=${options[source_basename]:-${ppa%%/*}-$ID-${ppa#*/}-$package_dist}
  local lock_fd stage arch stamp='' mirrors=${options[mirrors]:-} created_mirrors=''
  local files=() retired=() components='' source_components='' check_lists_file='' migrate_sources='' merged
  local signer='' retry_key=''
  exec {lock_fd}<"$list_dir" && flock "$lock_fd" || return 1
  stage=$(mktemp -d /tmp/setup-php-list.XXXXXXXX) || return 1
  trap 'if (( $? )) && [[ -n "$created_mirrors" ]]; then sudo rm -f -- "$mirrors"; fi; rm -rf "$stage"' EXIT
  chmod 755 "$stage" && mkdir -m 755 "$stage/current" && mkdir -m 700 "$stage/gpg" "$stage/entries" || return 1
  arch=$(dpkg --print-architecture) || return 1
  if [[ "${runner:-}" != self-hosted && -n "${RUNNER_TEMP:-}" ]]; then stamp="$RUNNER_TEMP/os_lists_$name.sources"; fi

  check_lists || return 1
  merged=$(merge_components "$components" "$branches")
  if [[ -n "$check_lists_file" && "$merged" = "$components" ]]; then
    if [[ "${options[operation]:-}" = --check ]]; then echo "$check_lists_file"; return 0; fi
    if [[ -z "$migrate_sources" ]] && reuse_list; then
      (( ${#retired[@]} )) || return 0
      install_lists '' '' "${retired[@]}"
      return
    fi
    [[ -n "$retry_key" || -n "$migrate_sources" || -n "$mirror_url" || ( -n "$mirrors" && ! -s "$mirrors" ) ]] || return 1
  elif [[ -n "${options[operation]:-}" ]]; then
    return 1
  fi
  [[ "${options[component_policy]:-merge}" != merge ]] || branches=$merged
  configure_repository "$3"
)

# Select the repository settings for the requested PPA.
add_ppa() (
  set_base_version || return 1
  local -A archive=()
  case "${1:-}" in
    --check|--update) archive[operation]=$1; shift ;;
  esac
  local ppa=${1:-ondrej/php} suite=${4:-$VERSION_CODENAME} branches=${5:-main}
  local name=${ppa##*/} primary="https://packages.sury.org" mirror="https://ppa.setup-php.com" fallback=
  case "$ppa" in
    ondrej/php|ondrej/apache2)
      archive[source_basename]=$name
      archive[keyring]="$key_dir/debsuryorg-archive-keyring.gpg"
      archive[key_mirror]="$mirror/keys/sury/$name.gpg"
      archive[aliases]="ppa.launchpad.net/$ppa/ubuntu ppa.launchpadcontent.net/$ppa/ubuntu ppa.setup-php.com/$ppa/ubuntu"
      archive[mirror_by_hash]=force
      if [[ "$name" = php ]]; then
        archive[mirrors]=/etc/apt/setup-php-sury-mirrors.txt
        archive[alternate]="$mirror/sury"
        [[ "$ID" != ubuntu ]] || fallback="$mirror/sury/"
      else
        fallback="$mirror/apache2/"
      fi
      if [[ -n "${2:-}" ]]; then
        fallback=''
        unset 'archive[alternate]' 'archive[mirrors]'
      fi
      # Sury now publishes the Debian debug packages in main.
      # shellcheck disable=SC2034 # Passed by name to add_list.
      archive[component_policy]=replace
      add_list "$ppa" "${2:-$primary/$name/}" "$primary/$name/apt.gpg" "$suite" "$branches" "$fallback" archive ;;
    *)
      [[ -n "${2:-}" ]] || return 1
      add_list "$ppa" "$2" "${3:-}" "$suite" "$branches" '' archive ;;
  esac
)

# Use the same repository configuration for detection, setup and refresh.
check_ppa() {
  check_lists_file=$(add_ppa --check "$1" "${2:-}" '' "${3:-}" "${4:-}")
}

update_ppa() {
  add_ppa --update "$@"
}

list_dir='/etc/apt/sources.list.d'
key_dir='/usr/share/keyrings'
