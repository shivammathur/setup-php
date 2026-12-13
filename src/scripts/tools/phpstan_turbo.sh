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

# Check the release URL before prefetching PIE and the installed version before using it.
supports_phpstan_turbo() {
  local release=$1 minimum=2.2.6 config
  [[ "${version:?}" =~ ${nightly_versions:?} ]] && return 1
  phpstan_version_ge "$version" 8.2 || return 1
  [[ "$HOSTTYPE" = x86_64 || "$HOSTTYPE" = arm64 || "$HOSTTYPE" = aarch64 ]] || return 1

  # Debug symbols alone do not make PHP a debug build.
  config=$(<"${php_config:?}") || return 1
  [[ "$config" = *--enable-debug* ]] && return 1
  [[ "$OSTYPE" = darwin* && "$config" = *--enable-zts* ]] && return 1

  case "$release" in
    */releases/latest/download/phpstan.phar)
      [[ "$OSTYPE" != darwin* || "$HOSTTYPE" != x86_64 ]]
      return
      ;;
    */releases/download/*/phpstan.phar)
      release=${release##*/releases/download/}
      release=${release%/phpstan.phar}
      ;;
  esac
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
