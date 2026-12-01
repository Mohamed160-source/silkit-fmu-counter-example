cmake_minimum_required(VERSION 3.16)

project(silkit_fmu_counter LANGUAGES C)

# 64-bit Co-Simulation FMUs for the SIL Kit FMU Importer.
# A normal build packages an FMU for the host platform.
# scripts/build.sh also cross-compiles the Windows DLL and writes
# prebuilt/*.fmu with both binaries.

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE Release CACHE STRING "Build type" FORCE)
endif()

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_SHARED_LIBRARY_PREFIX "")

if(NOT CMAKE_SIZEOF_VOID_P EQUAL 8)
  message(FATAL_ERROR "Build a 64-bit binary. The FMU Importer x64 build loads x86_64-* binaries only.")
endif()

if(WIN32)
  set(FMI_PLATFORM "x86_64-windows")
elseif(CMAKE_SYSTEM_NAME STREQUAL "Linux")
  set(FMI_PLATFORM "x86_64-linux")
else()
  message(FATAL_ERROR "Unsupported system ${CMAKE_SYSTEM_NAME}. This example targets Windows x64 and Linux x64.")
endif()

set(FMI_HEADERS "${CMAKE_SOURCE_DIR}/third_party/fmi3/headers")

function(add_counter_fmu target_name model_source)
  add_library(${target_name} SHARED
    fmus/common/fmu3_cs.c
    ${model_source})
  target_include_directories(${target_name} PRIVATE
    "${CMAKE_SOURCE_DIR}/fmus/common"
    "${FMI_HEADERS}")
  set_target_properties(${target_name} PROPERTIES
    OUTPUT_NAME "${target_name}"
    C_VISIBILITY_PRESET default)
  if(MSVC)
    target_compile_definitions(${target_name} PRIVATE _CRT_SECURE_NO_WARNINGS)
    target_compile_options(${target_name} PRIVATE /W4)
  else()
    target_compile_options(${target_name} PRIVATE -Wall -Wextra -Wpedantic)
  endif()
  if(MINGW)
    # Keep the DLL free of libgcc / libwinpthread so the importer can load it
    # from a temporary directory that contains only the FMU contents.
    target_link_options(${target_name} PRIVATE
      -static-libgcc
      -Wl,-Bstatic
      -lwinpthread
      -Wl,-Bdynamic)
  endif()

  if(FMI_PLATFORM STREQUAL "x86_64-linux")
    set(_lib_arg "-DLIB_LINUX=$<TARGET_FILE:${target_name}>")
  else()
    set(_lib_arg "-DLIB_WINDOWS=$<TARGET_FILE:${target_name}>")
  endif()

  # A separate output, not POST_BUILD, so an edit to the XML repackages the
  # FMU even when the shared library itself did not need to be relinked.
  add_custom_command(
    OUTPUT "${CMAKE_BINARY_DIR}/${target_name}.fmu"
    COMMAND ${CMAKE_COMMAND}
            -DNAME=${target_name}
            -DXML=${CMAKE_SOURCE_DIR}/fmus/${target_name}/modelDescription.xml
            -DOUT=${CMAKE_BINARY_DIR}/${target_name}.fmu
            -DSTAGING=${CMAKE_BINARY_DIR}/staging/${target_name}
            -DSOURCE_DIR=${CMAKE_SOURCE_DIR}
            -DMODEL_SOURCE=${CMAKE_SOURCE_DIR}/${model_source}
            ${_lib_arg}
            -P ${CMAKE_SOURCE_DIR}/cmake/package_fmu.cmake
    DEPENDS
            ${target_name}
            "${CMAKE_SOURCE_DIR}/fmus/${target_name}/modelDescription.xml"
            "${CMAKE_SOURCE_DIR}/fmus/common/fmu3_cs.c"
            "${CMAKE_SOURCE_DIR}/fmus/common/fmu3_cs.h"
            "${CMAKE_SOURCE_DIR}/${model_source}"
    VERBATIM
    COMMENT "Packaging ${target_name}.fmu (${FMI_PLATFORM})")
  add_custom_target(${target_name}_fmu ALL
    DEPENDS "${CMAKE_BINARY_DIR}/${target_name}.fmu")
endfunction()

add_counter_fmu(CounterSender fmus/CounterSender/sender.c)
add_counter_fmu(CounterReceiver fmus/CounterReceiver/receiver.c)
