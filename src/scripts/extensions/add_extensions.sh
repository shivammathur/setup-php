# Function to log result of installing extension.
add_extension_log() {
  if check_extension "${1%%-*}"; then
    add_log "${tick:?}" "$1" "$2"
  else
    add_log "${cross:?}" "$1" "${3:-Could not install $1 on PHP ${semver:?}}"
  fi
}

# Function to test if extension is loaded.
check_extension() {
  local extension=$1
  local extension_list=/tmp/php${version:?}_extensions
  # Match complete module names, never PHP startup diagnostics mentioning them.
  local names=(-e "$extension")
  case "$extension" in
    mysql) names+=(-e mysqli -e mysqlnd -e pdo_mysql) ;;
    opcache) names+=(-e "Zend OPcache") ;;
    ioncube) names+=(-e "ionCube Loader" -e "the ionCube PHP Loader") ;;
  esac
  if [ ! -e "$extension_list" ]; then
    php -m > "$extension_list" || return 1
  fi
  grep -Fixq "${names[@]}" "$extension_list" || php -m | grep -Fixq "${names[@]}"
}

# Function to test the loaded version of an extension.
check_extension_version() {
  local extension=$1
  local ext_version=$2
  php -d display_errors=0 -r "exit(phpversion(\$argv[1]) === \$argv[2] ? 0 : 1);" -- "$extension" "$ext_version" >/dev/null 2>&1
}

# Function to check if extension is shared
shared_extension() {
  [ -e "${ext_dir:?}/$1.so" ]
}

# Function to enable cached extension's dependencies.
enable_cache_extension_dependencies() {
  if [ -d /tmp/extcache ] && shared_extension "$1"; then
    cache_dir=$(find /tmp/extcache -maxdepth 1 -type d -regex ".*$1[0-9]*")
    if [[ -n "$cache_dir" ]]; then
      IFS=" " read -r -a deps <<<"$(find "$cache_dir" -maxdepth 1 -type f -name "*" -exec basename {} \; | tr '\n' ' ')"
      IFS="#" read -r -a deps_enable <<<"$(printf -- "-d ${2}=%s.so#" "${deps[@]}")"
      if [[ -n "${deps[*]}" ]] && php "${deps_enable[@]}" -d "${2}=$1.so" -m 2>/dev/null | grep -Fixq -- "$1"; then
        for ext in "${deps[@]}"; do
          sudo rm -rf /tmp/extcache/"$ext"
          enable_extension "$ext" "$2"
        done
      fi
    fi
  fi
}

# Function to enable existing extensions.
enable_extension() {
  if ! check_extension "$1" && shared_extension "$1"; then
    modules_dir="/var/lib/php/modules/${version:?}"
    [ -d "$modules_dir" ] && sudo find "$modules_dir" -path "*disabled*$1" -delete
    enable_extension_dependencies "$1" "$2"
    enable_cache_extension_dependencies "$1" "$2"
    if ! [[ "${version:?}" =~ ${old_versions:?} ]] && command -v phpenmod >/dev/null 2>&1; then
      sudo sed -Ei "/=(.*\/)?\"?$extension(.so)?\"?$/d" "$pecl_file"
      mod="${ini_dir:?}"/../mods-available/"$1".ini
      if ! [ -e "$mod" ]; then
        priority="${3:-20}";
        mod_priority_line="$(grep -E "^$1=" "${src:?}/configs/mod_priority")";
        [ -n "$mod_priority_line" ] && priority=$(echo "$mod_priority_line" | cut -d'=' -f 2)
        local module="${4:-${ext_dir:?}/$1.so}"
        (echo "; priority=$priority"; echo "$2=$module") | sudo tee "$mod" >/dev/null
      fi
      sudo phpenmod -v "$version" "$1" >/dev/null 2>&1
    else
      echo "$2=${ext_dir:?}/$1.so" | sudo tee -a "${pecl_file:-${ini_file[@]}}" >/dev/null
    fi
  fi
}

# Function to enable array of extensions
enable_extensions() {
  local extensions=("$@")
  to_wait=()
  for ext in "${extensions[@]}"; do
    enable_extension "$ext" extension >/dev/null 2>&1 &
    to_wait+=($!)
  done
  wait "${to_wait[@]}"
}

# Function to get a map of extensions and their dependent shared extensions.
get_extension_map() {
  php -d'error_reporting=0' "${src:?}"/scripts/extensions/extension_map.php /tmp/map"$version".orig >/dev/null 2>&1
}

# Function to enable extension dependencies which are also extensions.
enable_extension_dependencies() {
  local extension=$1
  local prefix=$2
  [ -e /tmp/extdisabled/"$version"/"$extension" ] || return;
  get_extension_map
  for dependency in $(grep "$extension:" /tmp/map"$version".orig | cut -d ':' -f 2 | tr '\n' ' '); do
    enable_extension "$dependency" "$prefix"
  done
  rm /tmp/extdisabled/"$version"/"$extension"
}

# Function to disable dependent extensions.
disable_extension_dependents() {
  local extension=$1
  for dependent in $(grep -E ".*:.*\s$extension(\s|$)" /tmp/map"$version".orig | cut -d ':' -f 1 | tr '\n' ' '); do
    disable_extension_helper "$dependent" true
    add_log "${tick:?}" ":$extension" "Disabled $dependent as it depends on $extension"
  done
}

# Function to disable an extension.
disable_extension() {
  local extension=$1
  if check_extension "$extension"; then
    if shared_extension "$extension"; then
      disable_extension_helper "$extension" true
      (! check_extension "$extension" && add_log "${tick:?}" ":$extension" "Disabled") ||
        add_log "${cross:?}" ":$extension" "Could not disable $extension on PHP ${semver:?}"
    else
      add_log "${cross:?}" ":$extension" "Could not disable $extension on PHP $semver as it not a shared extension"
    fi
  elif shared_extension "$extension"; then
    add_log "${tick:?}" ":$extension" "Disabled"
  else
    add_log "${tick:?}" ":$extension" "Could not find $extension on PHP $semver"
  fi
}

# Function to disable shared extensions.
disable_all_shared() {
  get_extension_map
  sudo sed -i.orig -E -e "/^(zend_)?extension\s*=/d" "${ini_file[@]}" "$pecl_file" 2>/dev/null || true
  sudo find "${ini_dir:-$scan_dir}"/.. -name "*.ini" -not -path "*php.ini" -not -path "*phar.ini" -not -path "*pecl.ini" -not -path "*mods-available*" -delete >/dev/null 2>&1 || true
  mkdir -p /tmp/extdisabled/"$version"
  sudo rm -f /tmp/php"$version"_extensions
  sudo find "$ext_dir" -name '*.so' -print0 | xargs -0 -n 1 basename -s .so | xargs -I{} touch /tmp/extdisabled/"$version"/{}
  add_log "${tick:?}" "none" "Disabled all shared extensions"
}

# Function to configure PECL.
configure_pecl() {
  [ -z "${pecl_file:-${ini_file[@]}}" ] && return
  if ! [ -e /tmp/pecl_config ]; then
    for script in pear pecl; do
      sudo "$script" channel-update "$script".php.net
    done
    echo '' | sudo tee /tmp/pecl_config >/dev/null 2>&1
  fi
}

# Function to add an extension.
add_extension() {
  local extension=$1
  local prefix=$2
  enable_extension "$extension" "$prefix"
  if check_extension "$extension"; then
    add_log "${tick:?}" "$extension" "Enabled"
  else
    add_extension_helper "$extension" "$prefix"
  fi
}

# Function to get the PECL version of an extension.
get_pecl_version() {
  local extension=$1
  local requested=${2:-stable}
  local states=("stable" "rc" "preview" "beta" "alpha" "devel" "snapshot")
  local curl_opts=("${curl_opts[@]}" --fail)
  local stability major_version response pecl_version pattern
  response=$(get -s -n "" "https://pecl.php.net/rest/r/$extension/allreleases.xml") || response=
  if [[ "$requested" =~ ^[0-9] ]]; then
    # Preserve exact pins and PECL's case-sensitive archive directory names.
    pecl_version=$(echo "$response" | grep -Fio "<v>$requested</v>" | head -n 1 | cut -d '>' -f 2 | cut -d '<' -f 1)
    echo "${pecl_version:-$requested}"
    return
  fi
  requested="$(echo "$requested" | tr '[:upper:]' '[:lower:]')"
  # Only relax stable when the complete PECL release list contains no stable release.
  if [[ "$requested" = stable && "$response" = *'<r>'*'</r>'*'</a>'* ]] && ! grep -Fqi '<s>stable</s>' <<< "$response"; then
    requested=snapshot
  fi
  [[ " ${states[*]} " = *" $requested "* ]] || return 0
  IFS=' ' read -r -a states <<< "$(echo "${states[@]}" | grep -Eo ".*$requested")"
  stability="$(IFS='|' ; echo "${states[*]}")"
  major_version=${3:-'[0-9]+'}
  pattern="v>($major_version\.[0-9]+(\.[0-9]+)?)[^<]*</v>[[:space:]]*<s>($stability)<"
  if [[ "$requested" = rc || "$requested" = preview ]]; then
    pattern="$pattern|v>($major_version\.[0-9]+(\.[0-9]+)?)($stability)[0-9]*<"
  fi
  # PECL orders releases by version, so select the first acceptable state.
  echo "$response" | grep -Eio "$pattern" | head -n 1 | cut -d '>' -f 2 | cut -d '<' -f 1
}

# Install a prebuilt extension with PIE and enable it for the selected PHP.
pie_install() {
  [ -n "${pie_path:-}" ] || return 1
  local extension=$1 package=$2
  local pie_args=(install "$package" --no-interaction --skip-enable-extension --no-build-tools-check --no-system-dependencies-check
    "--with-php-config=${php_config:?}" --suppress-download-url-method=composer-default
    --suppress-download-url-method=pre-packaged-source --make-parallel-jobs=1)
  # Use the runner's Composer authentication without writing to its cache as root.
  # Skip VCS version detection for PIE's own project and system library scans for prebuilt binaries.
  sudo COMPOSER_HOME="${composer_home:?}" COMPOSER_CACHE_DIR=/dev/null COMPOSER_ROOT_VERSION=1.0.0 PKG_CONFIG_LIBDIR=/dev/null PKG_CONFIG_PATH= \
    "$(command -v php)" "$pie_path" "${pie_args[@]}" || return 1
  sudo rm -f /tmp/php"${version:?}"_extensions
  # Resolve prebuilt modules against the active PHP build when sharing an INI.
  enable_extension "$extension" extension '' "$extension.so" || return 1
  check_extension "$extension"
}

# Use the source installer on PHP 8.4 and above so extensions can be patched.
pecl_uses_source() {
  [[ $(printf "%s\n%s" "${version:?}" "8.3" | sort -V | head -n1) != "$version" ]]
}

# Function to install PECL extensions and accept default options
pecl_install() {
  local extension=$1
  local prefix=${2:-extension}
  add_pecl >/dev/null 2>&1
  disable_extension_helper "${extension%-*}" >/dev/null 2>&1
  if pecl_uses_source; then
    extension_version=${extension##*-};
    if [ "$extension_version" = "${extension%-*}" ]; then
      extension_version=$(get_pecl_version "$extension" "stable")
      [ -n "$extension_version" ] || return 1
    fi
    add_extension_from_source "${extension%-*}" https://pecl.php.net "${extension%-*}" "${extension%-*}" "$extension_version" "$prefix" pecl
    check_extension "${extension%-*}" && return 0 || return 1;
  else
    cpu_count="$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo '1')"
    local prefix_opts=()
    IFS=' ' read -r -a prefix_opts <<<"$(parse_args "$extension" CONFIGURE_PREFIX_OPTS)"
    suffix_opts="$(parse_args "$extension" CONFIGURE_OPTS) $(parse_args "$extension" CONFIGURE_SUFFIX_OPTS)"
    IFS=' ' read -r -a libraries <<<"$(parse_args "$extension" LIBS) $(parse_args "$extension" "$(uname -s)"_LIBS)"
    (( ${#libraries[@]} )) && add_libs "${libraries[@]}" >/dev/null 2>&1
    if [ "$version" = "5.3" ]; then
      yes '' 2>/dev/null | sudo env "${prefix_opts[@]}" MAKEFLAGS="-j $cpu_count" pecl install -f "$extension" >/dev/null 2>&1
    else
      yes '' 2>/dev/null | sudo env "${prefix_opts[@]}" MAKEFLAGS="-j $cpu_count" pecl install -f -D "$(parse_pecl_configure_options "$suffix_opts")" "$extension" >/dev/null 2>&1
    fi
    local exit_code=$?
    sudo pecl info "$extension" 2>/dev/null | grep -iq 'zend extension' && prefix=zend_extension
    enable_extension "${extension%-*}" "$prefix"
    return "$exit_code"
  fi
}

# PHP's build header lists bundled modules even when packaged as shared extensions.
is_bundled_extension() {
  if ! shared_extension "$1"; then
    php -n -r "exit(extension_loaded(\$argv[1]) ? 0 : 1);" -- "$1" >/dev/null 2>&1
    return
  fi
  grep -Fiqw "COMPILE_DL_$1" "$("${php_config:?}" --include-dir)/main/php_config.h" 2>/dev/null || return 1

  # A shared module such as zip can also have independent releases on PECL.
  local ext_version
  ext_version=$(php -n -d display_startup_errors=0 -d "$2=$1" -r "echo phpversion(\$argv[1]);" -- "$1" 2>/dev/null)
  [[ "$ext_version" = "${semver:?}" || "$ext_version" != *.* ]] ||
    ! get -s -n "" "https://pecl.php.net/rest/r/$1/allreleases.xml" | grep -Fiq "<v>$ext_version</v>"
}

# Function to install a specific version of PECL extension.
add_pecl_extension() {
  local extension=$1
  local pecl_version=$2
  local prefix=$3
  if is_bundled_extension "$extension" "$prefix"; then
    add_extension "$extension" "$prefix"
    return
  fi
  if [[ $pecl_version =~ (alpha|beta|rc|snapshot|preview|devel) ]]; then
    pecl_version=$(get_pecl_version "$extension" "$pecl_version")
  fi
  # Cache versioned extensions using suffixless copies in extension_dir.
  if [ -n "$pecl_version" ] && [ -e "${ext_dir:?}/$extension-$pecl_version" ]; then
    sudo cp "${ext_dir:?}/$extension-$pecl_version" "${ext_dir:?}/$extension.so"
    sudo rm -f /tmp/php"${version:?}"_extensions
  fi
  enable_extension "$extension" "$prefix"
  ext_version=$(php -d display_errors=0 -r "echo phpversion('$extension');" 2>/dev/null)
  if check_extension "$extension" && [[ -z "$pecl_version" || (-n "$pecl_version" && "${ext_version/-/}" == "$pecl_version") ]]; then
    [ -n "$pecl_version" ] && sudo cp "${ext_dir:?}/$extension.so" "${ext_dir:?}/$extension-$pecl_version" 2>/dev/null || true
    add_log "${tick:?}" "$extension" "Enabled"
  else
    [ -n "$pecl_version" ] && sudo rm -f "${ext_dir:?}/$extension-$pecl_version"
    [ -n "$pecl_version" ] && pecl_version="-$pecl_version"
    if ! pecl_install "$extension$pecl_version" "$prefix"; then
      [ "${fail_fast:?}" = "true" ] && add_log "${cross:?}" "$extension$pecl_version" "Could not install $extension$pecl_version on PHP ${semver:?}"
      (add_extension "$extension" "$(get_extension_prefix "$extension")" >/dev/null 2>&1)
    fi
    if ! extension_version="$(php -d display_errors=0 -d display_startup_errors=0 -r "echo phpversion('$extension'); exit(extension_loaded('$extension') ? 0 : 1);" 2>/dev/null)"; then
      add_log "${cross:?}" "$extension" "Could not install $extension on PHP ${semver:?}"
      return
    fi
    if [ -n "$pecl_version" ] && [ "${extension_version/-/}" != "${pecl_version#-}" ]; then
      # phpversion() can differ from the release. Unlike a direct archive download,
      # pecl install -f can substitute the latest release for an invalid pin.
      if [ "$fail_fast" = "true" ] && ! pecl_uses_source &&
        ! sudo pecl list 2>/dev/null | awk '{print $1 "-" $2}' | grep -Fixq "$extension$pecl_version"; then
        add_log "${cross:?}" "$extension-$extension_version" "Installed and enabled, but $extension$pecl_version was requested"
      fi
      add_log "!" "$extension-$extension_version" "Installed and enabled, but $extension$pecl_version was requested"
      echo "::warning::Installed $extension-$extension_version, but $extension$pecl_version was requested"
      return
    fi
    if [ -n "$pecl_version" ] && [ "${extension_version/-/}" = "${pecl_version#-}" ]; then
      sudo cp "${ext_dir:?}/$extension.so" "${ext_dir:?}/$extension$pecl_version" 2>/dev/null || true
    fi
    [ -n "$extension_version" ] && extension_version="-$extension_version"
    add_log "${tick:?}" "$extension$extension_version" "Installed and enabled"
  fi
}

# Function to setup pre-release extensions using PECL.
add_unstable_extension() {
  local extension=$1
  local stability=$2
  local prefix=$3
  if is_bundled_extension "$extension" "$prefix"; then
    add_extension "$extension" "$prefix"
    return
  fi
  pecl_version=$(get_pecl_version "$extension" "$stability")
  if [ -z "$pecl_version" ]; then
    add_log "${cross:?}" "$extension-$stability" "No release found with minimum stability $stability"
    return
  fi
  add_pecl_extension "$extension" "$pecl_version" "$prefix"
}

# Function to get extension prefix
get_extension_prefix() {
  echo "$1" | grep -Eq "xdebug([2-3])?$|opcache|ioncube|eaccelerator" && echo zend_extension || echo extension
}
