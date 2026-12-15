# Function to add sudo
add_sudo() {
  if ! command -v sudo >/dev/null; then
    check_package sudo || apt-get update
    apt-get install -y sudo || (apt-get update && apt-get install -y sudo)
  fi
}

# Function to select the package installer.
set_apt_install() {
  local apt=apt-get
  command -v apt-fast >/dev/null && apt=apt-fast
  apt_install="sudo $debconf_fix $apt install -y --no-install-recommends -o Dpkg::Options::=--force-confnew"
}

# Function to setup environment for self-hosted runners.
self_hosted_helper() {
  sudo mkdir -p /opt/hostedtoolcache >/dev/null 2>&1 || true
  local packages=()
  mapfile -t packages < <(filter_packages apt-transport-https ca-certificates curl file make jq unzip autoconf automake gcc g++ gnupg)
  if [ "${#packages[@]}" -gt 0 ]; then
    install_packages "${packages[@]}"
  fi
}

# Function to fix broken packages.
fix_broken_packages() {
  sudo apt --fix-broken install -o Dpkg::Options::=--force-confnew >/dev/null 2>&1
}

# Function to install a package
install_packages() {
  packages=("$@")
  $apt_install "${packages[@]}" >/dev/null 2>&1 || (update_lists && fix_broken_packages && $apt_install "${packages[@]}" >/dev/null 2>&1)
}

# Function to disable an extension.
disable_extension_helper() {
  local extension=$1
  local disable_dependents=${2:-false}
  get_extension_map
  if [ "$disable_dependents" = "true" ]; then
    disable_extension_dependents "$extension"
  fi
  sudo sed -Ei "/=(.*\/)?\"?$extension(.so)?\"?$/d" "${ini_file[@]}" "$pecl_file"
  sudo find "$ini_dir"/.. -name "*-$extension.ini" -not -path "*phar.ini" -not -path "*pecl.ini" -not -path "*mods-available*" -delete >/dev/null 2>&1 || true
  sudo rm -f /tmp/php"$version"_extensions
  mkdir -p /tmp/extdisabled/"$version"
  echo '' | sudo tee /tmp/extdisabled/"$version"/"$extension" >/dev/null 2>&1
}

# Function to add PDO extension.
add_pdo_extension() {
  pdo_ext="pdo_$1"
  if check_extension "$pdo_ext"; then
    add_log "${tick:?}" "$pdo_ext" "Enabled"
  else
    ext=$1
    ext_name=$1
    if shared_extension pdo; then
      disable_extension_helper pdo
      echo "extension=pdo.so" | sudo tee "${ini_file[@]/php.ini/conf.d/10-pdo.ini}" >/dev/null 2>&1
    fi
    if [ "$ext" = "mysql" ]; then
      enable_extension "mysqlnd" "extension"
      ext_name='mysqli'
    elif [ "$ext" = "dblib" ]; then
      ext_name="sybase"
    elif [ "$ext" = "firebird" ]; then
      install_packages libfbclient2 >/dev/null 2>&1
      enable_extension "pdo_firebird" "extension"
      ext_name="interbase"
    elif [ "$ext" = "sqlite" ]; then
      ext="sqlite3"
      ext_name="sqlite3"
    fi
    add_extension "$ext_name" "extension" >/dev/null 2>&1
    add_extension "$pdo_ext" "extension" >/dev/null 2>&1
    add_extension_log "$pdo_ext" "Enabled"
  fi
}

# Function to check for a package candidate, optionally matching its architecture.
check_package() {
  apt-cache show --no-all-versions "$1" 2>/dev/null | grep -q "^Architecture: ${2:-.*}$"
}

# Function to filter out installed packages
filter_packages() {
  [ "$#" -gt 0 ] || return 0
  local package architecture status
  local -A installed=()
  while IFS=$'\t' read -r package architecture status; do
    [[ "$status" = [ih]'i ' ]] && status=1 || status=0
    installed["$package"]=$(( ${installed["$package"]:-1} && status ))
    installed["$package:$architecture"]=$status
  done < <(dpkg-query -W -f='${Package}\t${Architecture}\t${db:Status-Abbrev}\n' -- "$@" 2>/dev/null)
  for package in "$@"; do
    [ "${installed[$package]:-0}" -eq 1 ] || printf '%s\n' "$package"
  done
}

# Use compatible PECL releases when the apt repository lacks older PHP packages.
install_pecl_fallback() {
  local release=$1
  case "$version-$1" in
    7.[01]-ast) release=ast-1.0.16 ;;
    7.3-ds) release=ds-1.3.0 ;;
    7.0-swoole) release=swoole-4.3.6 ;;
    7.1-swoole) release=swoole-4.5.11 ;;
    7.[2-4]-swoole) release=swoole-4.8.13 ;;
    8.0-swoole) release=swoole-5.1.8 ;;
    8.1-swoole) release=swoole-6.1.10 ;;
  esac
  [[ "$version-$1" = 8.[01]-swoole ]] && install_packages libbrotli-dev
  pecl_install "$release"
}

# Helper function to add an extension.
add_extension_helper() {
  local extension=$1
  packages=(php"$version"-"$extension")
  add_ppa ondrej/php >/dev/null 2>&1 || update_ppa ondrej/php
  [ "${debug:?}" = "debug" ] && check_package php"$version"-"$extension"-dbgsym && packages+=(php"$version"-"$extension"-dbgsym)
  (check_package "${packages[0]}" && install_packages "${packages[@]}") || install_pecl_fallback "$extension"
  add_extension_log "$extension" "Installed and enabled"
  sudo chmod 777 "${ini_file[@]}"
}

# Function to setup phpize and php-config.
add_devtools() {
  tool=$1
  if ! command -v "$tool$version" >/dev/null; then
    install_packages "php$version-dev"
  fi
  switch_version "phpize" "php-config"
  add_extension xml extension >/dev/null 2>&1
  add_log "${tick:?}" "$tool" "Added $tool $semver"
}

# Function to setup PHP from the shivammathur/php-builder builds.
setup_php_builder() {
  if [[ -n "${asan:-}" && "$version" =~ ${no_asan_builds:?} ]]; then
    add_log "${cross:?}" "PHP" "ASAN is only supported for PHP 8.0+"
    exit 1
  fi
  run_script "php-builder" "${runner:?}" "$version" "${debug:?}" "${ts:?}" "${asan:-}"
}

# Function to setup PHP 5.3, PHP 5.4 and PHP 5.5.
setup_old_versions() {
  run_script "php5-ubuntu" "$version"
}

# Function to setup PHP from the cached builds.
setup_cached_versions() {
  run_script "php-ubuntu" "$version" "${debug:?}" "${ts:?}"
}

# Function to get the link path for an alternative.
alternative_link() {
  case "$1" in
  php-cgi-bin) echo "/usr/lib/cgi-bin/php" ;;
  php-fpm) echo "/usr/sbin/php-fpm" ;;
  php-fpm.sock) echo "/run/php/php-fpm.sock" ;;
  *) echo "/usr/bin/$1" ;;
  esac
}

# Function to get the target path for an alternative.
alternative_target() {
  case "$1" in
  php-cgi-bin) echo "/usr/lib/cgi-bin/php$version" ;;
  php-fpm) echo "/usr/sbin/php-fpm$version" ;;
  php-fpm.sock) echo "/run/php/php$version-fpm.sock" ;;
  *) echo "/usr/bin/$1$version" ;;
  esac
}

# Function to register an alternative if the versioned binary exists but is missing.
register_alternative() {
  local tool=$1
  local link target priority state_file
  target="$(alternative_target "$tool")"
  [ -e "$target" ] || return 0
  state_file="/var/lib/dpkg/alternatives/$tool"
  if sudo test -r "$state_file" && sudo grep -Fxq "$target" "$state_file"; then
    return 0
  fi
  link="$(alternative_link "$tool")"
  priority="${version//./}"
  sudo update-alternatives --install "$link" "$tool" "$target" "$priority" >/dev/null 2>&1
}

# Function to register and switch an alternative.
set_alternative() {
  local tool=$1
  local target
  target="$(alternative_target "$tool")"
  [ -e "$target" ] || return 0
  register_alternative "$tool" || return 1
  sudo update-alternatives --set "$tool" "$target" >/dev/null 2>&1
}

# Function to add PECL.
add_pecl() {
  add_devtools phpize >/dev/null 2>&1
  if ! command -v pecl >/dev/null; then
    install_packages php-pear
  fi
  configure_pecl >/dev/null 2>&1
  pear_version=$(get_tool_version "pecl" "version")
  add_log "${tick:?}" "PECL" "Added PECL $pear_version"
}

# Function to switch versions of PHP binaries.
switch_version() {
  tools=("$@")
  to_wait=()
  if ! (( ${#tools[@]} )); then
    tools+=(php-cgi-bin php-fpm php-fpm.sock pear pecl php phar phar.phar php-cgi php-config phpize phpdbg)
  fi
  for tool in "${tools[@]}"; do
    set_alternative "$tool" &
    to_wait+=($!)
  done
  wait "${to_wait[@]}"
}

# Function to get packages to install
get_php_packages() {
  sed "s/[^ ]*/php$version-&/g" "$src"/configs/php_packages | tr '\n' ' '
  if [ "${debug:?}" = "debug" ]; then
    sed "s/[^ ]*/php$version-&-dbgsym/g" "$src"/configs/php_debug_packages | tr '\n' ' '
  fi
}

# Function to install packaged PHP
add_packaged_php() {
  add_ppa ondrej/php >/dev/null 2>&1 || update_ppa ondrej/php
  IFS=' ' read -r -a packages <<<"$(get_php_packages)"
  install_packages "${packages[@]}"
}

# Function to update PHP.
update_php() {
  initial_version="$(php_semver)$(php_extra_version)"
  add_php
  updated_version="$(php_semver)$(php_extra_version)"
  if [ "$updated_version" != "$initial_version" ]; then
    status="Updated to"
  else
    status="Found"
  fi
}

# Function to install PHP.
add_php() {
  if [ "${runner:?}" = "self-hosted" ] || [ "${use_builds_cache:-true}" = "false" ]; then
    # Sury's Ubuntu archive does not publish the PHP CLI debug symbols.
    if [[ "$version" =~ ${php_builder_versions:?} || "$ts" = "zts" || -n "${asan:-}" ||
          ( "$debug" = "debug" && "$ID $ID_LIKE" == *ubuntu* ) ]]; then
        setup_php_builder
    else
      add_packaged_php
      switch_version >/dev/null 2>&1
      add_pecl
    fi
  elif [[ "$version" =~ ${old_versions:?} ]]; then
    setup_old_versions
  else
    setup_cached_versions
  fi
  status="Installed"
}

# Function to ini file for pear and link it to each SAPI.
link_pecl_file() {
  echo '' | sudo tee "$pecl_file" >/dev/null 2>&1
  for file in "${ini_file[@]}"; do
    sapi_scan_dir="$(realpath -m "$(dirname "$file")")/conf.d"
    if [ "$sapi_scan_dir" != "$scan_dir" ] && ! [ -h "$sapi_scan_dir" ]; then
      sudo mkdir -p "$sapi_scan_dir"
      sudo ln -sf "$pecl_file" "$sapi_scan_dir/99-pecl.ini"
    fi
  done
}

# Function to get extra version.
php_extra_version() {
  if [ -e /etc/php/"$version"/COMMIT ]; then
    echo " ($(cat "/etc/php/$version/COMMIT"))"
  fi
}

# Function to set php.ini
add_php_config() {
  php_lib_dir=/usr/lib/php/"$version"
  current_ini="$php_lib_dir"/php.ini-current
  current=$(cat "$current_ini" 2>/dev/null)
  if [ "$current" = "$ini" ]; then
    return;
  fi
  if [[ "$ini" = "production" && "x$current" != "xproduction" ]]; then
    echo "${ini_file[@]}" | xargs -n 1 -P 6 sudo cp "$php_lib_dir"/php.ini-production
    if [ -e "$php_lib_dir"/php.ini-production.cli ]; then
      sudo cp "$php_lib_dir"/php.ini-production.cli "$ini_dir"/php.ini
    fi
  elif [ "$ini" = "development" ]; then
    echo "${ini_file[@]}" | xargs -n 1 -P 6 sudo cp "$php_lib_dir"/php.ini-development
  elif [ "$ini" = "none" ]; then
    echo '' | sudo tee "${ini_file[@]}" >/dev/null 2>&1
  fi
  echo "$ini" | sudo tee "$current_ini" >/dev/null 2>&1
}

# Function to Setup PHP
setup_php() {
  step_log "Setup PHP"
  if [ "${builds_cache_warning:-false}" = "true" ]; then
    add_log "!" "PHP" "Cached PHP builds are experimental on this runner and may fail to install"
  fi
  sudo mkdir -m 777 -p /var/run /run/php
  php_config="$(command -v php-config)"
  check_pre_installed
  if [[ -z "$php_config" ]] || [ "$(php_semver | cut -c 1-3)" != "$version" ]; then
    if [ ! -e "/usr/bin/php$version" ] || [ ! -e "/usr/bin/php-config$version" ]; then
      add_php >/dev/null 2>&1
    else
      if ! [[ "$version" =~ ${old_versions:?} ]]; then
        switch_version >/dev/null 2>&1
      fi
      if [ "${update:?}" = "true" ]; then
        update_php >/dev/null 2>&1
      else
        status="Switched to"
      fi
    fi
    php_config="$(command -v php-config)"
  else
    if [ "$update" = "true" ]; then
      update_php >/dev/null 2>&1
    else
      status="Found"
    fi
  fi
  if ! command -v php"$version" >/dev/null; then
    add_log "${cross:?}" "PHP" "Could not setup PHP $version"
    exit 1
  fi
  ext_dir="/usr/$(grep -Po "extension_dir=..[^/]*/\K[^'\"]*" "$php_config")"
  if [[ "$ts" = zts && "${ext_dir%-asan}" != *-zts ]] || [[ -n "$asan" && "$ext_dir" != *-asan ]]; then
    add_log "$cross" "PHP" "Could not setup the requested PHP $version build"
    exit 1
  fi
  ini_dir="$(php_ini_path)"
  # NTS and ZTS share the module INI but use different extension directories.
  local turbo_ini="$ini_dir/../mods-available/phpstan_turbo.ini"
  if [ -f "$turbo_ini" ]; then
    if grep -q '^extension=/usr/lib/php/' "$turbo_ini"; then
      sudo sed -Ei 's@^extension=/usr/lib/php/[^/]+/phpstan_turbo\.so$@extension=phpstan_turbo.so@' "$turbo_ini"
    fi
    [ -f "$ext_dir/phpstan_turbo.so" ] || sudo phpdismod -v "$version" phpstan_turbo
  fi
  scan_dir="$ini_dir"/conf.d
  pecl_file="$scan_dir"/99-pecl.ini
  semver="$(php_semver)"
  extra_version="$(php_extra_version)"
  export ext_dir
  mapfile -t ini_file < <(sudo find "$ini_dir/.." -name "php.ini" -exec readlink -m {} +)
  link_pecl_file
  configure_php
  set_output "php-version" "$semver"
  sudo rm -rf /usr/local/bin/phpunit >/dev/null 2>&1
  sudo chmod 777 "${ini_file[@]}" "$pecl_file" "${tool_path_dir:?}"
  sudo cp "$src"/configs/pm/*.json "$RUNNER_TOOL_CACHE/"
  add_log "${tick:?}" "PHP" "$status PHP $semver$extra_version"
}

# Variables
version=${1:-'8.6'}
ini=${2:-'production'}
src=${0%/*}/..
debconf_fix="DEBIAN_FRONTEND=noninteractive"
scripts="$src"/scripts

add_sudo >/dev/null 2>&1
set_apt_install >/dev/null 2>&1

. /etc/os-release
# shellcheck source=.
. "${scripts:?}"/unix.sh
. "${scripts:?}"/tools/ppa.sh
. "${scripts:?}"/tools/add_tools.sh
. "${scripts:?}"/extensions/source.sh
. "${scripts:?}"/extensions/add_extensions.sh
read_env
self_hosted_setup
setup_php
