cmake_minimum_required(VERSION 3.14)

set(EPHEMERAL_DIR "${CMAKE_CURRENT_SOURCE_DIR}/ephemeral")
include("${EPHEMERAL_DIR}/generated_config.cmake")

set(FLUTTER_LIBRARY "${EPHEMERAL_DIR}/flutter_windows.dll")

if(DEFINED FLUTTER_TARGET_PLATFORM)
  message(STATUS "Flutter target platform: ${FLUTTER_TARGET_PLATFORM}")
endif()

add_custom_command(
  OUTPUT "${FLUTTER_LIBRARY}" ${FLUTTER_LIBRARY_HEADERS}
  COMMAND "${FLUTTER_ROOT}/bin/cache/dart-sdk/bin/dart" --disable-dart-dev
          "${FLUTTER_ROOT}/packages/flutter_tools/bin/flutter_tools.dart"
          assemble
          --no-version-check
          --output="${EPHEMERAL_DIR}"
          ${FLUTTER_ASSEMBLE_ARGS}
  DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/CMakeLists.txt"
  VERBATIM
)

add_custom_target(flutter_assemble DEPENDS "${FLUTTER_LIBRARY}")

add_library(flutter INTERFACE)
target_include_directories(flutter INTERFACE "${EPHEMERAL_DIR}")
target_link_libraries(flutter INTERFACE "${FLUTTER_LIBRARY}")

set(WRAPPER_ROOT "${EPHEMERAL_DIR}/cpp_client_wrapper")
add_library(flutter_wrapper_plugin STATIC
  "${WRAPPER_ROOT}/engine_method_result.cc"
  "${WRAPPER_ROOT}/flutter_engine.cc"
  "${WRAPPER_ROOT}/flutter_view_controller.cc"
)
target_include_directories(flutter_wrapper_plugin PUBLIC "${WRAPPER_ROOT}")
target_link_libraries(flutter_wrapper_plugin PUBLIC flutter)

add_library(flutter_wrapper_app STATIC
  "${WRAPPER_ROOT}/engine_method_result.cc"
  "${WRAPPER_ROOT}/flutter_engine.cc"
  "${WRAPPER_ROOT}/flutter_view_controller.cc"
  "${CMAKE_CURRENT_SOURCE_DIR}/generated_plugin_registrant.cc"
)
target_include_directories(flutter_wrapper_app PUBLIC "${WRAPPER_ROOT}")
target_link_libraries(flutter_wrapper_app PUBLIC flutter)

function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  set_target_properties(${TARGET} PROPERTIES
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN YES)
endfunction()

include("${EPHEMERAL_DIR}/generated_plugins.cmake")
