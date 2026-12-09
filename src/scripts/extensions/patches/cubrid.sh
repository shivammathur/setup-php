patch_cubrid() {
  if [[ ${version:?} =~ ^7\. ]] && [ -f cci-src/cci/CMakeLists.txt ]; then
    sed -i.bak -e 's/ ${CMAKE_DL_LIBS}/ LINK_PRIVATE ${CMAKE_DL_LIBS}/g' \
      -e 's/DEFINED EP_TARGETS/TARGET libopenssl/g' cci-src/cci/CMakeLists.txt
  fi
}
