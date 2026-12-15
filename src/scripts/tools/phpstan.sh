# Check the requested version before prefetching PIE and the installed version before using it.
needs_phpstan_pie() {
  local release=$1 minimum=2.2.6 config
  # Prebuilt Turbo binaries crash during analysis with the ASAN allocator.
  [[ -n "${asan:-}" || "${version:?}" =~ ${nightly_versions:?} ]] && return 1
  tool_version_ge "$version" 8.2 || return 1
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
  elif tool_version_ge "$version" 8.6; then
    minimum=2.3.1
  fi
  tool_version_ge "$release" "$minimum" || return 1

  # Only request releases with prebuilt binaries for Intel macOS and ZTS Linux.
  if [[ "$OSTYPE" = darwin* && "$HOSTTYPE" = x86_64 ]]; then
    ! tool_version_ge "$release" 2.2.14
  elif [[ "$OSTYPE" = linux* && "$config" = *--enable-zts* ]]; then
    ! tool_version_ge "$release" 2.2.15 || tool_version_ge "$release" 2.3.1
  fi
}

# Match Turbo to the installed PHAR, including when switching versions.
add_phpstan() {
  local tool_version=$1 use_pie=$2
  local message="Added phpstan $tool_version"
  if shared_extension phpstan_turbo && check_extension phpstan_turbo; then
    disable_extension phpstan_turbo >/dev/null 2>&1
  fi
  if [ "$use_pie" = true ]; then
    if ! pie_install phpstan_turbo "phpstan/turbo:$tool_version" >/dev/null 2>&1; then
      add_log "${cross:?}" phpstan "$message but could not install turbo"
      return 1
    fi
    message="Added phpstan and turbo $tool_version"
  fi
  add_log "${tick:?}" phpstan "$message"
}
