# Assemble one FMU zip. Invoked as:
#   cmake -P cmake/package_fmu.cmake -DNAME=... -DXML=... -DOUT=... -DSTAGING=...
#        -DSOURCE_DIR=... -DMODEL_SOURCE=...
#        [-DLIB_LINUX=path] [-DLIB_WINDOWS=path]

if(NOT DEFINED NAME OR NOT DEFINED XML OR NOT DEFINED OUT OR NOT DEFINED STAGING
   OR NOT DEFINED SOURCE_DIR OR NOT DEFINED MODEL_SOURCE)
  message(FATAL_ERROR "package_fmu.cmake is missing NAME, XML, OUT, STAGING, SOURCE_DIR, or MODEL_SOURCE")
endif()

if(NOT EXISTS "${XML}")
  message(FATAL_ERROR "modelDescription not found: ${XML}")
endif()
if(NOT EXISTS "${MODEL_SOURCE}")
  message(FATAL_ERROR "model source not found: ${MODEL_SOURCE}")
endif()

file(REMOVE_RECURSE "${STAGING}")
file(MAKE_DIRECTORY "${STAGING}/sources" "${STAGING}/resources")

# file(COPY) keeps the source file name. The FMU root entry must be
# called modelDescription.xml.
file(COPY "${XML}" DESTINATION "${STAGING}")
get_filename_component(_xml_name "${XML}" NAME)
if(NOT _xml_name STREQUAL "modelDescription.xml")
  file(RENAME "${STAGING}/${_xml_name}" "${STAGING}/modelDescription.xml")
endif()

function(fmu_add_binary platform_dir library_path)
  if(library_path STREQUAL "" OR NOT EXISTS "${library_path}")
    return()
  endif()
  set(dest "${STAGING}/binaries/${platform_dir}")
  file(MAKE_DIRECTORY "${dest}")
  file(COPY "${library_path}" DESTINATION "${dest}")
endfunction()

if(DEFINED LIB_LINUX)
  fmu_add_binary("x86_64-linux" "${LIB_LINUX}")
endif()
if(DEFINED LIB_WINDOWS)
  fmu_add_binary("x86_64-windows" "${LIB_WINDOWS}")
endif()

if(NOT EXISTS "${STAGING}/binaries")
  message(FATAL_ERROR "No FMU binary was provided for ${NAME}")
endif()

file(COPY
  "${SOURCE_DIR}/fmus/common/fmu3_cs.c"
  "${SOURCE_DIR}/fmus/common/fmu3_cs.h"
  "${MODEL_SOURCE}"
  DESTINATION "${STAGING}/sources")

file(WRITE "${STAGING}/resources/readme.txt"
"This FMU ships no extra resource files.
The FMU Importer still passes this directory as resourcePath.
")

get_filename_component(_out_dir "${OUT}" DIRECTORY)
file(MAKE_DIRECTORY "${_out_dir}")
file(REMOVE "${OUT}")

execute_process(
  COMMAND "${CMAKE_COMMAND}" -E tar cf "${OUT}" --format=zip
          modelDescription.xml binaries resources sources
  WORKING_DIRECTORY "${STAGING}"
  RESULT_VARIABLE _tar_rc
)
if(NOT _tar_rc EQUAL 0)
  message(FATAL_ERROR "Failed to create ${OUT} (cmake -E tar exit ${_tar_rc})")
endif()

message(STATUS "Wrote ${OUT}")
