cmake_minimum_required(VERSION 3.14)
project(televault LANGUAGES CXX)

set(BINARY_NAME "televault")

cmake_policy(SET CMP0091 NEW)
set(CMAKE_MSVC_RUNTIME_LIBRARY "MultiThreaded$<$<CONFIG:Debug>:Debug>")
add_definitions(-DUNICODE -D_UNICODE)

function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  set_target_properties(${TARGET} PROPERTIES
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN YES)
endfunction()

set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})
add_subdirectory(runner)

include(flutter/generated_plugins.cmake)

set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "Install path" FORCE)

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "."
  COMPONENT Runtime)
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/flutter/ephemeral/flutter_windows.dll"
  DESTINATION "." COMPONENT Runtime)
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/flutter/ephemeral/icudtl.dat"
  DESTINATION "data" COMPONENT Runtime)
install(DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/build/flutter_assets"
  DESTINATION "data" COMPONENT Runtime)

foreach(PLUGIN IN LISTS FLUTTER_PLUGIN_NAMES)
  add_compile_definitions(UNICODE _UNICODE)
endforeach()

if(PLUGIN_BUNDLED_LIBRARIES)
  set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
  set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
  set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")
  foreach(bundled_library ${PLUGIN_BUNDLED_LIBRARIES})
    install(FILES "${bundled_library}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)
  endforeach()
endif()
