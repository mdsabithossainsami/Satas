cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")
file(STRINGS "${CMAKE_SOURCE_DIR}/../pubspec.yaml" SATAS_VERSION_LINE REGEX "^version:")
string(REGEX REPLACE "version: *([0-9.]+).*" "\\1" SATAS_VERSION "${SATAS_VERSION_LINE}")
add_definitions(-DSATAS_VERSION="${SATAS_VERSION}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK ${CMAKE_DL_LIBS})

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Start code that also works with an older C library (see old_start.cc). Not for debug: it changes nothing there.
if(CMAKE_SYSTEM_PROCESSOR STREQUAL "x86_64" AND NOT CMAKE_BUILD_TYPE MATCHES "Debug")
  target_sources(${BINARY_NAME} PRIVATE "old_start.cc")
  set_source_files_properties("old_start.cc" PROPERTIES COMPILE_OPTIONS "-fno-stack-protector;-fno-lto")
  foreach(part crti.o crtbeginS.o crtendS.o crtn.o)
    execute_process(COMMAND ${CMAKE_CXX_COMPILER} -print-file-name=${part}
      OUTPUT_VARIABLE START_${part} OUTPUT_STRIP_TRAILING_WHITESPACE)
  endforeach()
  target_link_options(${BINARY_NAME} PRIVATE -nostartfiles "${START_crti.o}" "${START_crtbeginS.o}")
  target_link_libraries(${BINARY_NAME} PRIVATE "${START_crtendS.o}" "${START_crtn.o}")
endif()
