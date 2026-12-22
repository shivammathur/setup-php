add_blackfire_linux() {
  local mirror=https://packagecloud.io/blackfire-io/stable
  # shellcheck disable=SC2034 # Passed by name to add_list.
  local -A archive=([key_mirror]="$mirror/gpgkey" [mirrors]=/etc/apt/setup-php-blackfire-mirrors.txt)
  sudo mkdir -p /var/run/blackfire /etc/blackfire
  add_list debian/blackfire http://packages.blackfire.io/debian https://packages.blackfire.io/gpg.key any main "$mirror/any/" archive || return 1
  install_packages blackfire || return 1
  sudo chmod 777 /etc/blackfire/agent
}

add_blackfire_darwin() {
  sudo mkdir -p /usr/local/var/run
  add_brew_tap blackfireio/homebrew-blackfire
  safe_brew install blackfire
}

blackfire_config() {
  without_trace blackfire_config_helper
}

blackfire_config_helper() {
  if [[ -n $BLACKFIRE_SERVER_ID ]] && [[ -n $BLACKFIRE_SERVER_TOKEN ]]; then
    blackfire agent:config --server-id="$BLACKFIRE_SERVER_ID" --server-token="$BLACKFIRE_SERVER_TOKEN"
    if [ "$os" = "Linux" ]; then
      if [ -d /run/systemd/system ]; then
        sudo systemctl start blackfire-agent
      else
        sudo service blackfire-agent start
      fi
    elif [ "$os" = "Darwin" ]; then
      brew services start blackfire
    fi
  fi
  if [[ -n $BLACKFIRE_CLIENT_ID ]] && [[ -n $BLACKFIRE_CLIENT_TOKEN ]]; then
    blackfire client:config --client-id="$BLACKFIRE_CLIENT_ID" --client-token="$BLACKFIRE_CLIENT_TOKEN"
  fi
}

# Function to add blackfire cli.
add_blackfire() {
  os="$(uname -s)"
  [ "$os" = "Linux" ] && add_blackfire_linux >/dev/null 2>&1
  [ "$os" = "Darwin" ] && add_blackfire_darwin >/dev/null 2>&1
  tool_version=$(get_tool_version "blackfire" "version")
  if [ -z "$tool_version" ]; then
    add_log "${cross:?}" "blackfire" "Could not setup blackfire"
    return 1
  fi
  blackfire_config >/dev/null 2>&1
  add_log "${tick:?}" "blackfire" "Added blackfire $tool_version"
}
