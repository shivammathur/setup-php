# Compare dotted numeric versions without starting another process.
phpstan_version_ge() {
  local current=$1 minimum=$2
  while (( 10#${current%%.*} == 10#${minimum%%.*} )); do
    [[ "$current" == *.* ]] || return 0
    current=${current#*.}
    minimum=${minimum#*.}
  done
  (( 10#${current%%.*} > 10#${minimum%%.*} ))
}

# Check the requested version before prefetching PIE and the installed version before using it.
supports_phpstan_turbo() {
  local release=$1 minimum=2.2.6 config
  [[ "${version:?}" =~ ${nightly_versions:?} ]] && return 1
  phpstan_version_ge "$version" 8.2 || return 1
  [[ "$HOSTTYPE" = x86_64 || "$HOSTTYPE" = arm64 || "$HOSTTYPE" = aarch64 ]] || return 1

  # Debug symbols alone do not make PHP a debug build.
  config=$(<"${php_config:?}") || return 1
  [[ "$config" = *--enable-debug* ]] && return 1
  [[ "$OSTYPE" = darwin* && "$config" = *--enable-zts* ]] && return 1

  if [ "$release" = latest ]; then
    [[ "$OSTYPE" != darwin* || "$HOSTTYPE" != x86_64 ]]
    return
  fi
  [[ "$release" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  if [ "$version" = 8.2 ]; then
    minimum=2.3.3
  elif phpstan_version_ge "$version" 8.6; then
    minimum=2.3.1
  fi
  phpstan_version_ge "$release" "$minimum" || return 1

  # Only request releases with prebuilt binaries for Intel macOS and ZTS Linux.
  if [[ "$OSTYPE" = darwin* && "$HOSTTYPE" = x86_64 ]]; then
    ! phpstan_version_ge "$release" 2.2.14
  elif [[ "$OSTYPE" = linux* && "$config" = *--enable-zts* ]]; then
    ! phpstan_version_ge "$release" 2.2.15 || phpstan_version_ge "$release" 2.3.1
  fi
}

# Download PIE alongside the PHAR, but only install it after verifying PHPStan.
add_phpstan_helper() (
  local release=${1:-latest} asset="download/$1" tool_version
  local pie_file='' pie_pid=''
  [ "$release" = latest ] && asset=latest/download
  if [ ! -f "$tool_path_dir/pie" ] && supports_phpstan_turbo "$release" && pie_file=$(mktemp); then
    download_tool "$pie_file" "$pie_url" >/dev/null &
    pie_pid=$!
    trap 'wait; rm -f "$pie_file"' EXIT
  fi

  add_tool "https://github.com/phpstan/phpstan/releases/$asset/phpstan.phar" phpstan '-V' --no-log "${2:-}" || return 1
  local message="Added phpstan $tool_version"
  if supports_phpstan_turbo "$tool_version"; then
    if [ -n "$pie_pid" ] && ! wait "$pie_pid"; then
      rm -f "$pie_file"
    fi
    if ! pie_install phpstan_turbo "phpstan/turbo:$tool_version" "$pie_file" >/dev/null 2>&1; then
      add_log "$cross" phpstan "$message but could not install turbo"
      return 1
    fi
    message="Added phpstan and turbo $tool_version"
  fi
  add_log "$tick" phpstan "$message"
)

add_phpstan() {
  add_phpstan_helper "$@" || [ "$fail_fast" != true ] || exit 1
}
