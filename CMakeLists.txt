# =============================================================================
# CMakeLists.txt - GNU Awk Native Windows (MSVC) & OpenWatcom 32-bit DOS Build
#
# Orchestrates locating or fetching upstream gawk (5.4.60), build-time
# config.h generation, C99-to-C89 CST source transformation via auto-win-msvc,
# POSIX/BSD/Linux polyfill linking, CPack installer packaging (ZIP, NSIS, WiX),
# and CTest functional verification.
#
# Parameters / Cache Variables:
#   GAWK_SOURCE_DIR                       - Path to upstream gawk source tree.
#   FETCHCONTENT_SOURCE_DIR_AUTO_WIN_MSVC - Path to local auto-win-msvc tree.
#   GAWK_BUILD_EXTENSIONS                 - Builds dynamic extensions (.dll).
#   BUILD_TESTING                         - Enables CTest functional tests.
# =============================================================================

cmake_minimum_required(VERSION 3.24)

if(CMAKE_SYSTEM_NAME STREQUAL "DOS" AND NOT CMAKE_SYSTEM_PROCESSOR STREQUAL "I86")
    if(NOT DEFINED CMAKE_SYSTEM_PROCESSOR OR CMAKE_SYSTEM_PROCESSOR STREQUAL "")
        set(CMAKE_SYSTEM_PROCESSOR "I386")
    endif()
    if(NOT DEFINED CMAKE_C_COMPILER)
        find_program(_gawk_wcl386 NAMES wcl386)
        if(_gawk_wcl386)
            set(CMAKE_C_COMPILER "${_gawk_wcl386}")
        endif()
    endif()
endif()

project(
    gawk-windows
    VERSION 5.4.60
    DESCRIPTION "GNU Awk pattern scanning and processing language for native Windows (MSVC) and 32-bit DOS (OpenWatcom)."
    HOMEPAGE_URL "https://www.gnu.org/software/gawk/"
    LANGUAGES C
)

include(FetchContent)
include(CTest)

if(CMAKE_SYSTEM_NAME STREQUAL "DOS" AND CMAKE_SYSTEM_PROCESSOR STREQUAL "I86")
    message(STATUS "Skipping 32-bit Protected-Mode gawk build on 16-bit Real Mode DOS (I86)")
    if(BUILD_TESTING)
        add_test(NAME gawk_i86_skip COMMAND "${CMAKE_COMMAND}" -E true)
    endif()
    return()
endif()

include("${CMAKE_CURRENT_SOURCE_DIR}/cmake/GenerateGawkHeaders.cmake")
gawk_scrub_git_env()

if(CMAKE_SYSTEM_NAME STREQUAL "DOS" OR (CMAKE_C_COMPILER_ID MATCHES "Watcom" AND NOT WIN32))
    set(GAWK_TARGET_DOS TRUE)
    set(GAWK_TARGET_POSIX FALSE)
elseif(NOT WIN32)
    set(GAWK_TARGET_DOS FALSE)
    set(GAWK_TARGET_POSIX TRUE)
else()
    set(GAWK_TARGET_DOS FALSE)
    set(GAWK_TARGET_POSIX FALSE)
endif()

# -----------------------------------------------------------------------------
# 1. Load auto-win-msvc Compatibility Layer
# -----------------------------------------------------------------------------
if(NOT FETCHCONTENT_SOURCE_DIR_AUTO_WIN_MSVC)
    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/auto-win-msvc/CMakeLists.txt")
        get_filename_component(_awm_dir "${CMAKE_CURRENT_SOURCE_DIR}/auto-win-msvc" ABSOLUTE)
        set(FETCHCONTENT_SOURCE_DIR_AUTO_WIN_MSVC "${_awm_dir}" CACHE PATH "Path to local auto-win-msvc source tree")
    elseif(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/../auto-win-msvc/CMakeLists.txt")
        get_filename_component(_awm_dir "${CMAKE_CURRENT_SOURCE_DIR}/../auto-win-msvc" ABSOLUTE)
        set(FETCHCONTENT_SOURCE_DIR_AUTO_WIN_MSVC "${_awm_dir}" CACHE PATH "Path to local auto-win-msvc source tree")
    endif()
endif()

if(DEFINED BUILD_SHARED_LIBS)
    set(_gawk_had_build_shared_libs TRUE)
    set(_gawk_saved_build_shared_libs "${BUILD_SHARED_LIBS}")
else()
    set(_gawk_had_build_shared_libs FALSE)
endif()
set(_gawk_saved_build_testing "${BUILD_TESTING}")
set(BUILD_SHARED_LIBS OFF)
set(BUILD_TESTING OFF)
set(AUTO_WIN_MSVC_BUILD_TESTING OFF)
if(GAWK_TARGET_DOS)
    set(AUTO_WIN_MSVC_SINGLE_THREADED ON)
endif()

FetchContent_Declare(
    auto_win_msvc
    GIT_REPOSITORY             https://github.com/SamuelMarks/auto-win-msvc.git
    GIT_TAG                    master
    GIT_REMOTE_UPDATE_STRATEGY CHECKOUT
)
FetchContent_MakeAvailable(auto_win_msvc)

if(_gawk_had_build_shared_libs)
    set(BUILD_SHARED_LIBS "${_gawk_saved_build_shared_libs}")
    unset(_gawk_saved_build_shared_libs)
else()
    unset(BUILD_SHARED_LIBS)
endif()
unset(_gawk_had_build_shared_libs)
set(BUILD_TESTING "${_gawk_saved_build_testing}")
unset(_gawk_saved_build_testing)

# -----------------------------------------------------------------------------
# 2. Upstream gawk Source Location Discovery
# -----------------------------------------------------------------------------
if(NOT DEFINED GAWK_SOURCE_DIR)
    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/gawk/awk.h")
        get_filename_component(GAWK_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/gawk" ABSOLUTE)
    elseif(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/../gawk/awk.h")
        get_filename_component(GAWK_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../gawk" ABSOLUTE)
    endif()
endif()

if(NOT DEFINED GAWK_SOURCE_DIR OR NOT EXISTS "${GAWK_SOURCE_DIR}/awk.h")
    set(GAWK_SOURCE_DIR "${CMAKE_CURRENT_BINARY_DIR}/_deps/gawk_upstream-src")
    gawk_ensure_source(DEST_DIR "${GAWK_SOURCE_DIR}")
endif()

# -----------------------------------------------------------------------------
# 3. Generate Build-Time config.h
# -----------------------------------------------------------------------------
set(GAWK_GEN_DIR "${CMAKE_CURRENT_BINARY_DIR}/gawk_generated")
set(GAWK_TRANSFORM_DIR "${CMAKE_CURRENT_BINARY_DIR}/src_gen")
set(_gen_args
    GAWK_DIR "${GAWK_SOURCE_DIR}"
    OUT_DIR "${GAWK_GEN_DIR}"
)
if(GAWK_TARGET_DOS)
    list(APPEND _gen_args TARGET_DOS)
elseif(GAWK_TARGET_POSIX)
    list(APPEND _gen_args TARGET_POSIX)
endif()
gawk_generate_build_files(${_gen_args})

# -----------------------------------------------------------------------------
# 4. Assemble GNU Awk Targets & Usage Requirements
# -----------------------------------------------------------------------------
include("${auto_win_msvc_SOURCE_DIR}/cmake/AutoWinMsvcTransform.cmake")

add_library(gawk_common INTERFACE)

target_include_directories(gawk_common INTERFACE
    "${GAWK_GEN_DIR}"
    "${GAWK_TRANSFORM_DIR}"
    "${GAWK_TRANSFORM_DIR}/support"
    "${GAWK_TRANSFORM_DIR}/missing_d"
    "${GAWK_TRANSFORM_DIR}/posix"
    $<$<BOOL:${WIN32}>:${GAWK_TRANSFORM_DIR}/pc>
    "${GAWK_SOURCE_DIR}"
    "${GAWK_SOURCE_DIR}/support"
    "${GAWK_SOURCE_DIR}/missing_d"
    "${GAWK_SOURCE_DIR}/posix"
    $<$<BOOL:${WIN32}>:${GAWK_SOURCE_DIR}/pc>
    "${auto_win_msvc_SOURCE_DIR}/include"
)

target_compile_definitions(gawk_common INTERFACE
    HAVE_CONFIG_H=1
)

if(GAWK_TARGET_DOS)
    target_compile_definitions(gawk_common INTERFACE
        AUTO_WIN_MSVC_HAS_AUTOCONF_H=1
        ETIMEDOUT=60
        EWOULDBLOCK=18
        _SINGLE_THREAD=1
        _BOOL_DEFINED=1
    )
endif()

if(CMAKE_C_COMPILER_ID MATCHES "Watcom")
    target_compile_options(gawk_common INTERFACE
        -bt=dos
        -mf
        -3r
        -zq
        -d0
        -za99
        -ze
        -aa
        "-fi=${GAWK_GEN_DIR}/config.h"
        "-fi=${auto_win_msvc_SOURCE_DIR}/posix-core/include/posix-core.h"
    )
else()
    target_compile_features(gawk_common INTERFACE c_std_11)
    if(MSVC)
        target_compile_options(gawk_common INTERFACE
            /W0
            "/FI${GAWK_GEN_DIR}/config.h"
        )
    else()
        target_compile_options(gawk_common INTERFACE
            -w
            "SHELL:-include '${GAWK_GEN_DIR}/config.h'"
        )
    endif()
endif()

target_link_libraries(gawk_common INTERFACE auto-win-msvc)

set(_gawk_base_sources
    "${GAWK_SOURCE_DIR}/array.c"
    "${GAWK_SOURCE_DIR}/awkgram.c"
    "${GAWK_SOURCE_DIR}/awkmem.c"
    "${GAWK_SOURCE_DIR}/builtin.c"
    "${GAWK_SOURCE_DIR}/cint_array.c"
    "${GAWK_SOURCE_DIR}/command.c"
    "${GAWK_SOURCE_DIR}/debug.c"
    "${GAWK_SOURCE_DIR}/eval.c"
    "${GAWK_SOURCE_DIR}/ext.c"
    "${GAWK_SOURCE_DIR}/field.c"
    "${GAWK_SOURCE_DIR}/floatcomp.c"
    "${GAWK_SOURCE_DIR}/gawkapi.c"
    "${GAWK_SOURCE_DIR}/int_array.c"
    "${GAWK_SOURCE_DIR}/main.c"
    "${GAWK_SOURCE_DIR}/mpfr.c"
    "${GAWK_SOURCE_DIR}/msg.c"
    "${GAWK_SOURCE_DIR}/node.c"
    "${GAWK_SOURCE_DIR}/printf.c"
    "${GAWK_SOURCE_DIR}/profile.c"
    "${GAWK_SOURCE_DIR}/re.c"
    "${GAWK_SOURCE_DIR}/str_array.c"
    "${GAWK_SOURCE_DIR}/symbol.c"
    "${GAWK_SOURCE_DIR}/version.c"
    "${GAWK_SOURCE_DIR}/support/getopt.c"
    "${GAWK_SOURCE_DIR}/support/getopt1.c"
    "${GAWK_SOURCE_DIR}/support/random.c"
)

add_executable(gawk)
target_compile_definitions(gawk PRIVATE GAWK=1)
target_link_libraries(gawk PRIVATE gawk_common)

set(_gawk_transform_includes
    "${GAWK_GEN_DIR}"
    "${GAWK_SOURCE_DIR}"
    "${GAWK_SOURCE_DIR}/support"
    "${GAWK_SOURCE_DIR}/missing_d"
    "${GAWK_SOURCE_DIR}/posix"
)
if(WIN32)
    list(APPEND _gawk_transform_includes "${GAWK_SOURCE_DIR}/pc")
endif()

if(GAWK_TARGET_DOS)
    auto_win_msvc_transform_sources(
        OUTPUT_VAR _gawk_dos_sources
        OUTPUT_DIR "${GAWK_TRANSFORM_DIR}"
        SOURCE_ROOT "${GAWK_SOURCE_DIR}"
        TRANSFORM_HEADERS
        SOURCES
            ${_gawk_base_sources}
            "${GAWK_SOURCE_DIR}/support/minrx.c"
            "${GAWK_SOURCE_DIR}/io.c"
            "${GAWK_SOURCE_DIR}/gawkmisc.c"
            "${GAWK_SOURCE_DIR}/replace.c"
        INCLUDE_DIRS
            ${_gawk_transform_includes}
    )
    target_sources(gawk PRIVATE ${_gawk_dos_sources})
    if(CMAKE_C_COMPILER_ID MATCHES "Watcom")
        target_link_options(gawk PRIVATE
            "SHELL:option stack=524288"
            "$<$<CONFIG:Debug,RelWithDebInfo>:SHELL:option symfile>"
        )
    endif()
else()
    auto_win_msvc_transform_sources(
        OUTPUT_VAR _gawk_main_sources
        OUTPUT_DIR "${GAWK_TRANSFORM_DIR}"
        SOURCE_ROOT "${GAWK_SOURCE_DIR}"
        TRANSFORM_HEADERS
        SOURCES
            ${_gawk_base_sources}
            "${GAWK_SOURCE_DIR}/support/minrx.c"
            "${GAWK_SOURCE_DIR}/io.c"
            "${GAWK_SOURCE_DIR}/gawkmisc.c"
        INCLUDE_DIRS
            ${_gawk_transform_includes}
    )

    auto_win_msvc_transform_sources(
        OUTPUT_VAR _gawk_replace_sources
        OUTPUT_DIR "${GAWK_TRANSFORM_DIR}"
        SOURCE_ROOT "${GAWK_SOURCE_DIR}"
        SOURCES
            "${GAWK_SOURCE_DIR}/replace.c"
        INCLUDE_DIRS
            ${_gawk_transform_includes}
    )
    add_library(gawk_replace OBJECT)
    target_sources(gawk_replace PRIVATE ${_gawk_replace_sources})
    target_compile_definitions(gawk_replace PRIVATE GAWK=1 GAWK_IN_REPLACE_C=1)
    target_link_libraries(gawk_replace PRIVATE gawk_common)

    target_sources(gawk PRIVATE
        ${_gawk_main_sources}
        $<TARGET_OBJECTS:gawk_replace>
    )

    if(WIN32)
        auto_win_msvc_transform_sources(
            OUTPUT_VAR _gawk_popen_sources
            OUTPUT_DIR "${GAWK_TRANSFORM_DIR}"
            SOURCE_ROOT "${GAWK_SOURCE_DIR}"
            SOURCES
                "${GAWK_SOURCE_DIR}/pc/popen.c"
            INCLUDE_DIRS
                ${_gawk_transform_includes}
        )
        add_library(gawk_popen OBJECT)
        target_sources(gawk_popen PRIVATE ${_gawk_popen_sources})
        target_compile_definitions(gawk_popen PRIVATE GAWK=1 popen=_popen pclose=_pclose)
        target_link_libraries(gawk_popen PRIVATE gawk_common)
        target_sources(gawk PRIVATE $<TARGET_OBJECTS:gawk_popen>)
    endif()

    if(MSVC)
        target_link_options(gawk PRIVATE
            /ALTERNATENAME:popen=_popen
            /ALTERNATENAME:pclose=_pclose
        )
    endif()
    if(WIN32)
        target_link_libraries(gawk PRIVATE
            ws2_32
            kernel32
            user32
            advapi32
        )
    else()
        find_library(_gawk_libm m)
        if(_gawk_libm)
            target_link_libraries(gawk PRIVATE "${_gawk_libm}")
        endif()
        if(CMAKE_DL_LIBS)
            target_link_libraries(gawk PRIVATE ${CMAKE_DL_LIBS})
        endif()
    endif()
endif()

option(GAWK_BUILD_EXTENSIONS "Build GNU Awk dynamic extensions (.dll)" OFF)
if(GAWK_BUILD_EXTENSIONS AND NOT GAWK_TARGET_DOS)
    foreach(_ext IN ITEMS ordchr readfile revoutput revtwoway rwarray intdiv time fnmatch inplace)
        if(EXISTS "${GAWK_SOURCE_DIR}/extension/${_ext}.c")
            auto_win_msvc_transform_sources(
                OUTPUT_VAR _gawk_ext_${_ext}_srcs
                OUTPUT_DIR "${GAWK_TRANSFORM_DIR}"
                SOURCE_ROOT "${GAWK_SOURCE_DIR}"
                SOURCES "${GAWK_SOURCE_DIR}/extension/${_ext}.c"
                INCLUDE_DIRS ${_gawk_transform_includes}
            )
            add_library(gawk_ext_${_ext} SHARED)
            target_sources(gawk_ext_${_ext} PRIVATE ${_gawk_ext_${_ext}_srcs})
            set_target_properties(gawk_ext_${_ext} PROPERTIES
                OUTPUT_NAME "${_ext}"
                PREFIX ""
            )
            target_compile_definitions(gawk_ext_${_ext} PRIVATE
                HAVE_STRPTIME=1
            )
            if(WIN32)
                target_compile_definitions(gawk_ext_${_ext} PRIVATE
                    S_IREAD=0x0100
                    S_IWRITE=0x0080
                    mkstemp=gawk_ext_mkstemp
                )
            endif()
            if(MSVC)
                target_link_options(gawk_ext_${_ext} PRIVATE
                    /EXPORT:dl_load
                    /EXPORT:plugin_is_GPL_compatible
                )
            endif()
            target_link_libraries(gawk_ext_${_ext} PRIVATE gawk_common)
            install(TARGETS gawk_ext_${_ext} RUNTIME DESTINATION bin LIBRARY DESTINATION lib)
        endif()
    endforeach()
endif()

# -----------------------------------------------------------------------------
# 5. Install Rules & CPack Configuration
# -----------------------------------------------------------------------------
install(TARGETS gawk RUNTIME DESTINATION bin)
if(GAWK_TARGET_DOS AND DEFINED ENV{WATCOM})
    foreach(_dos_extender IN ITEMS dos32a.exe dos4gw.exe)
        if(EXISTS "$ENV{WATCOM}/binw/${_dos_extender}")
            install(FILES "$ENV{WATCOM}/binw/${_dos_extender}" DESTINATION bin)
        endif()
    endforeach()
endif()
foreach(_doc_file IN ITEMS README.md LICENSE-APACHE LICENSE-MIT LICENSE-CC0)
    if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/${_doc_file}")
        install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/${_doc_file}" DESTINATION .)
    endif()
endforeach()

include("${CMAKE_CURRENT_SOURCE_DIR}/CPackConfig.cmake")
include("${CMAKE_CURRENT_SOURCE_DIR}/CPackSourceConfig.cmake")
include(CPack)

# -----------------------------------------------------------------------------
# 6. CTest Functional Verification Suite
# -----------------------------------------------------------------------------
if(BUILD_TESTING)
    add_test(
        NAME test_upstream_immutability
        COMMAND "${CMAKE_COMMAND}"
            "-DGAWK_DIR=${GAWK_SOURCE_DIR}"
            -DCHECK_UPSTREAM_IMMUTABILITY=ON
            -P "${CMAKE_CURRENT_SOURCE_DIR}/cmake/GenerateGawkHeaders.cmake"
    )
    if(GAWK_TARGET_DOS)
        add_test(
            NAME gawk_dos_suite
            COMMAND gawk "BEGIN{n=split(9.5,b,/[.]/);a[RS]=42;print(a[RS]);if((n!=2)+(b[1]/2!=4.5))exit(1)}"
        )
    else()
        add_test(NAME gawk_version COMMAND gawk --version)
        add_test(NAME gawk_begin_print COMMAND gawk [=[BEGIN { print "hello gawk" }]=])
        add_test(NAME gawk_begin_end COMMAND gawk [=[BEGIN { s = 21; exit 0 } END { if (s * 2 != 42) exit 1 }]=])
        add_test(NAME gawk_math_arith COMMAND gawk [=[BEGIN { printf "%.2f\n", (10 + 20) / 4 }]=])
        add_test(NAME gawk_regex_match COMMAND gawk [=[BEGIN { if ("abc123xyz" ~ /[0-9]+/) exit 0; else exit 1 }]=])
        add_test(
            NAME gawk_minrx_ere
            COMMAND gawk [=[BEGIN { s = "item-4209"; if (s !~ /^[[:alpha:]]+-[0-9]{2,4}$/) exit 1; if (match(s, /([[:alpha:]]+)-([0-9]{2,4})/, m) == 0 || m[1] != "item" || m[2] != "4209") exit 1 }]=]
        )
        add_test(NAME gawk_field_split COMMAND gawk [=[BEGIN { n = split("a:b:c", arr, ":"); if (n == 3 && arr[2] == "b") print "ok"; else exit 1 }]=])
        add_test(NAME gawk_assoc_array COMMAND gawk [=[BEGIN { a["x"] = 42; a["y"] = 58; if (a["x"] + a["y"] == 100) exit 0; else exit 1 }]=])
        add_test(
            NAME gawk_file_redirection
            COMMAND gawk [=[BEGIN { f = "gawk_redir_test.tmp"; print "alpha 123" > f; close(f); rc = (getline line < f); close(f); if (rc != 1 || line != "alpha 123") exit 1 }]=]
        )
        add_test(
            NAME gawk_pipe_getline
            COMMAND gawk [=[BEGIN { cmd = "echo pipe_ok"; rc = (cmd | getline out); close(cmd); if (rc != 1 || out !~ /pipe_ok/) exit 1 }]=]
        )
    endif()
endif()
