#[=======================================================================[.rst:
GenerateGawkHeaders
-------------------

Pure CMake build-time ``config.h`` generation and upstream source verification
module for ``gawk-windows`` (Windows MSVC, 32-bit Protected-Mode OpenWatcom
DOS, and POSIX host builds):

1. ``gawk_ensure_source``: Fetches upstream GNU Awk at a pinned commit using
   shallow HTTPS fetches with multi-mirror fallback without modifying upstream
   sources.
2. ``gawk_parse_ac_init``: Extracts package metadata from ``configure.ac``.
3. ``gawk_build_config_h``: Synthesizes ``config.h`` for Windows, 32-bit DOS
   (``TARGET_DOS``), or POSIX hosts (``TARGET_POSIX``).
4. ``gawk_generate_build_files``: Writes ``config.h`` into ``OUT_DIR``. All C
   source lowering and POSIX/BSD header polyfills are delegated to
   ``auto-win-msvc`` and ``cdd-c``.
5. ``gawk_check_upstream_immutability``: Verifies ``git -C <dir> status
   --porcelain`` is completely empty.
#]=======================================================================]

if(NOT CMAKE_SCRIPT_MODE_FILE)
    include_guard(GLOBAL)
endif()

set(GAWK_DEFAULT_REV "9b2156156f47076b5e588448a89129cc59701a65")
set(GAWK_DEFAULT_REPOS
    "https://https.git.savannah.gnu.org/git/gawk.git"
    "https://git.savannah.gnu.org/git/gawk.git"
    "git://git.savannah.gnu.org/gawk.git"
)

string(ASCII 92 _GAWK_BS)
string(ASCII 34 _GAWK_DQ)
string(ASCII 10 _GAWK_NL)
string(ASCII 9 _GAWK_TAB)

# -----------------------------------------------------------------------------
# gawk_scrub_git_env()
#
# Unsets inherited Git hook environment variables (such as GIT_INDEX_FILE and
# GIT_DIR exported by `git commit`) so Git subprocesses operate strictly on
# their target repository path.
# -----------------------------------------------------------------------------
function(gawk_scrub_git_env)
    foreach(_git_env_var IN ITEMS
        GIT_DIR
        GIT_WORK_TREE
        GIT_INDEX_FILE
        GIT_PREFIX
        GIT_COMMON_DIR
        GIT_OBJECT_DIRECTORY
        GIT_ALTERNATE_OBJECT_DIRECTORIES
    )
        unset(ENV{${_git_env_var}})
    endforeach()
endfunction()

# -----------------------------------------------------------------------------
# gawk_ensure_source(
#   DEST_DIR <dir>
#   [COMMIT <sha>]
#   [REPO_URLS <url1> <url2> ...]
#   [RETRIES_PER_URL <n>]
#   [RETRY_DELAY_SEC <sec>]
# )
# -----------------------------------------------------------------------------
function(gawk_ensure_source)
    gawk_scrub_git_env()
    set(_options "")
    set(_one_value_args DEST_DIR COMMIT RETRIES_PER_URL RETRY_DELAY_SEC)
    set(_multi_value_args REPO_URLS)
    cmake_parse_arguments(ARG "${_options}" "${_one_value_args}" "${_multi_value_args}" ${ARGN})

    if(NOT ARG_DEST_DIR)
        message(FATAL_ERROR "gawk_ensure_source: DEST_DIR is required")
    endif()
    if(NOT ARG_COMMIT)
        set(ARG_COMMIT "${GAWK_DEFAULT_REV}")
    endif()
    if(NOT DEFINED ARG_REPO_URLS)
        set(ARG_REPO_URLS ${GAWK_DEFAULT_REPOS})
    endif()
    if(NOT DEFINED ARG_RETRIES_PER_URL)
        set(ARG_RETRIES_PER_URL 3)
    endif()
    if(NOT DEFINED ARG_RETRY_DELAY_SEC)
        set(ARG_RETRY_DELAY_SEC 2)
    endif()

    get_filename_component(_resolved "${ARG_DEST_DIR}" ABSOLUTE)
    if(EXISTS "${_resolved}/awk.h" AND EXISTS "${_resolved}/configure.ac")
        return()
    endif()

    set(_errors "")
    foreach(_url IN LISTS ARG_REPO_URLS)
        foreach(_attempt RANGE 1 ${ARG_RETRIES_PER_URL})
            if(EXISTS "${_resolved}")
                file(REMOVE_RECURSE "${_resolved}")
            endif()
            file(MAKE_DIRECTORY "${_resolved}")

            if(NOT _url MATCHES "^git://")
                execute_process(
                    COMMAND git init "${_resolved}"
                    RESULT_VARIABLE _init_rc
                    OUTPUT_VARIABLE _init_out
                    ERROR_VARIABLE _init_err
                    OUTPUT_STRIP_TRAILING_WHITESPACE
                    ERROR_STRIP_TRAILING_WHITESPACE
                )
                execute_process(
                    COMMAND git -C "${_resolved}"
                            -c http.lowSpeedLimit=1000
                            -c http.lowSpeedTime=30
                            fetch --depth 1 --no-tags "${_url}" "${ARG_COMMIT}"
                    RESULT_VARIABLE _fetch_rc
                    OUTPUT_VARIABLE _fetch_out
                    ERROR_VARIABLE _fetch_err
                    OUTPUT_STRIP_TRAILING_WHITESPACE
                    ERROR_STRIP_TRAILING_WHITESPACE
                )
                if(_init_rc EQUAL 0 AND _fetch_rc EQUAL 0)
                    execute_process(
                        COMMAND git -C "${_resolved}" checkout --force FETCH_HEAD
                        RESULT_VARIABLE _co_rc
                        OUTPUT_VARIABLE _co_out
                        ERROR_VARIABLE _co_err
                        OUTPUT_STRIP_TRAILING_WHITESPACE
                        ERROR_STRIP_TRAILING_WHITESPACE
                    )
                    if(_co_rc EQUAL 0 AND EXISTS "${_resolved}/awk.h")
                        return()
                    endif()
                    list(APPEND _errors "${_url} (shallow checkout attempt ${_attempt}): ${_co_err}")
                else()
                    list(APPEND _errors "${_url} (shallow fetch attempt ${_attempt}): ${_fetch_err}")
                endif()
            else()
                execute_process(
                    COMMAND git clone --no-checkout "${_url}" "${_resolved}"
                    RESULT_VARIABLE _clone_rc
                    OUTPUT_VARIABLE _clone_out
                    ERROR_VARIABLE _clone_err
                    OUTPUT_STRIP_TRAILING_WHITESPACE
                    ERROR_STRIP_TRAILING_WHITESPACE
                )
                if(_clone_rc EQUAL 0)
                    execute_process(
                        COMMAND git -C "${_resolved}" checkout --force "${ARG_COMMIT}"
                        RESULT_VARIABLE _co_rc
                        OUTPUT_VARIABLE _co_out
                        ERROR_VARIABLE _co_err
                        OUTPUT_STRIP_TRAILING_WHITESPACE
                        ERROR_STRIP_TRAILING_WHITESPACE
                    )
                    if(_co_rc EQUAL 0 AND EXISTS "${_resolved}/awk.h")
                        return()
                    endif()
                    list(APPEND _errors "${_url} (clone checkout attempt ${_attempt}): ${_co_err}")
                else()
                    list(APPEND _errors "${_url} (clone attempt ${_attempt}): ${_clone_err}")
                endif()
            endif()

            if(ARG_RETRY_DELAY_SEC GREATER 0)
                math(EXPR _sleep_sec "${ARG_RETRY_DELAY_SEC} * ${_attempt}")
                execute_process(COMMAND "${CMAKE_COMMAND}" -E sleep "${_sleep_sec}")
            endif()
        endforeach()
    endforeach()

    if(_errors)
        string(JOIN "; " _joined_errors ${_errors})
    else()
        set(_joined_errors "no repository URLs configured")
    endif()
    message(FATAL_ERROR "Failed to fetch upstream gawk (${ARG_COMMIT}): ${_joined_errors}")
endfunction()

# -----------------------------------------------------------------------------
# gawk_parse_ac_init(<configure_ac_text> <out_pkg_name> <out_version> <out_bugreport> <out_tarname>)
# -----------------------------------------------------------------------------
function(gawk_parse_ac_init CONFIGURE_AC_TEXT OUT_PKG_NAME OUT_VERSION OUT_BUGREPORT OUT_TARNAME)
    set(_pkg_name "GNU Awk")
    set(_version "5.4.60")
    set(_bugreport "bug-gawk@gnu.org")
    set(_tarname "gawk")

    set(_ac_re "AC_INIT${_GAWK_BS}(${_GAWK_BS}[?([^],]+)${_GAWK_BS}]?,[ ${_GAWK_TAB}]*${_GAWK_BS}[?([^],]+)${_GAWK_BS}]?,[ ${_GAWK_TAB}]*${_GAWK_BS}[?([^],]+)${_GAWK_BS}]?,[ ${_GAWK_TAB}]*${_GAWK_BS}[?([^],)]+)${_GAWK_BS}]?")
    string(REGEX MATCH "${_ac_re}" _ac_match "${CONFIGURE_AC_TEXT}")
    if(_ac_match)
        string(STRIP "${CMAKE_MATCH_1}" _pkg_name)
        string(STRIP "${CMAKE_MATCH_2}" _version)
        string(STRIP "${CMAKE_MATCH_3}" _bugreport)
        string(STRIP "${CMAKE_MATCH_4}" _tarname)
    endif()

    set(${OUT_PKG_NAME} "${_pkg_name}" PARENT_SCOPE)
    set(${OUT_VERSION} "${_version}" PARENT_SCOPE)
    set(${OUT_BUGREPORT} "${_bugreport}" PARENT_SCOPE)
    set(${OUT_TARNAME} "${_tarname}" PARENT_SCOPE)
endfunction()

# -----------------------------------------------------------------------------
# gawk_build_config_h(
#   PACKAGE_NAME <name>
#   VERSION <ver>
#   BUGREPORT <email>
#   TARNAME <tarname>
#   [TARGET_DOS]
#   [TARGET_POSIX]
#   OUTPUT_VAR <var>
# )
# -----------------------------------------------------------------------------
function(gawk_build_config_h)
    set(_options TARGET_DOS TARGET_POSIX)
    set(_one_value_args PACKAGE_NAME VERSION BUGREPORT TARNAME OUTPUT_VAR)
    set(_multi_value_args "")
    cmake_parse_arguments(ARG "${_options}" "${_one_value_args}" "${_multi_value_args}" ${ARGN})

    set(_pkg_string "${ARG_PACKAGE_NAME} ${ARG_VERSION}")
    set(_pkg_url "http://www.gnu.org/software/gawk/")
    if(ARG_TARGET_DOS)
        set(_shlibext "dxe")
    elseif(ARG_TARGET_POSIX)
        set(_shlibext "so")
    else()
        set(_shlibext "dll")
    endif()

    set(_cfg
        "/* Generated config.h for GNU Awk via gawk-windows & auto-win-msvc */\n"
        "#ifndef GAWK_AUTO_WIN_MSVC_CONFIG_H\n"
        "#define GAWK_AUTO_WIN_MSVC_CONFIG_H\n\n"
        "#define PACKAGE \"${ARG_TARNAME}\"\n"
        "#define PACKAGE_NAME \"${ARG_PACKAGE_NAME}\"\n"
        "#define PACKAGE_TARNAME \"${ARG_TARNAME}\"\n"
        "#define PACKAGE_VERSION \"${ARG_VERSION}\"\n"
        "#define VERSION \"${ARG_VERSION}\"\n"
        "#define PACKAGE_STRING \"${_pkg_string}\"\n"
        "#define PACKAGE_BUGREPORT \"${ARG_BUGREPORT}\"\n"
        "#define PACKAGE_URL \"${_pkg_url}\"\n\n"
        "#ifndef DEFPATH\n"
        "#define DEFPATH \".\"\n"
        "#endif\n"
        "#ifndef DEFLIBPATH\n"
        "#define DEFLIBPATH \".\"\n"
        "#endif\n"
        "#ifndef SHLIBEXT\n"
        "#define SHLIBEXT \"${_shlibext}\"\n"
        "#endif\n\n"
    )
    string(JOIN "" _cfg ${_cfg})
    set(_cfg_common [=[#define _GNU_SOURCE 1
#define _CRT_SECURE_NO_WARNINGS 1
#define _CRT_NONSTDC_NO_DEPRECATE 1
#ifndef _CRT_DECLARE_NONSTDC_NAMES
#define _CRT_DECLARE_NONSTDC_NAMES 1
#endif
#define _WINSOCK_DEPRECATED_NO_WARNINGS 1

#define STDC_HEADERS 1
#define PROTOTYPES 1
#define HAVE_STRINGIZE 1
#define HAVE_STDARG_H 1
#define HAVE_STDBOOL_H 1
#define HAVE_STDDEF_H 1
#define HAVE_STDINT_H 1
#define HAVE_STDIO_H 1
#define HAVE_STDLIB_H 1
#define HAVE_STRING_H 1
#define HAVE_STRINGS_H 1
#define HAVE_INTTYPES_H 1
#define HAVE_INTTYPES_H_WITH_UINTMAX 1
#define HAVE_LIMITS_H 1
#define HAVE_LOCALE_H 1
#define HAVE_MEMORY_H 1
#define HAVE_FCNTL_H 1
#define HAVE_SYS_STAT_H 1
#define HAVE_SYS_TYPES_H 1
#define HAVE_SYS_TIME_H 1
#define HAVE_SYS_PARAM_H 1
#define HAVE_UNISTD_H 1
#define HAVE_WCHAR_H 1
#define HAVE_WCTYPE_H 1
#define HAVE_WCTYPE 1
#define HAVE_WCTYPE_T 1
#define HAVE_WINT_T 1
#define HAVE_BTOWC 1
#define HAVE_ISWCTYPE 1
#define HAVE_ISWLOWER 1
#define HAVE_ISWUPPER 1
#define HAVE_TOWLOWER 1
#define HAVE_TOWUPPER 1
#define HAVE_MBRLEN 1
#define HAVE_MBRTOWC 1
#define HAVE_WCRTOMB 1
#define HAVE_WCSCOLL 1
#define HAVE_ATEXIT 1
#define HAVE_FMOD 1
#define HAVE_ISASCII 1
#define HAVE_ISBLANK 1
#define HAVE_INTMAX_T 1
#define HAVE_UINTMAX_T 1
#define HAVE_LONG_LONG 1
#define HAVE_LONG_LONG_INT 1
#define HAVE_UNSIGNED_LONG_LONG 1
#define HAVE_UNSIGNED_LONG_LONG_INT 1
#define HAVE_MEMCMP 1
#define HAVE_MEMCPY 1
#define HAVE_MEMMOVE 1
#define HAVE_MEMSET 1
#define HAVE_MKTIME 1
#define HAVE_SETENV 1
#define HAVE_SETLOCALE 1
#define HAVE_SNPRINTF 1
#define HAVE_STRCHR 1
#define HAVE_STRCOLL 1
#define HAVE_STRERROR 1
#define HAVE_STRCASECMP 1
#define HAVE_STRNCASECMP 1
#define HAVE_STRSIGNAL 1
#define HAVE_STRTOD 1
#define HAVE_STRTOUL 1
#define HAVE_SYSTEM 1
#undef HAVE_TIMEGM
#define HAVE_TZSET 1
#define HAVE_VPRINTF 1
#define HAVE_GETTIMEOFDAY 1
#define HAVE_LANGINFO_CODESET 1
#define GETPGRP_VOID 1
#define RETSIGTYPE void
#define SIZEOF_UNSIGNED_INT 4
#define TIME_WITH_SYS_TIME 1

/* Disable optional POSIX/GNU features not applicable to standalone builds */
#undef ENABLE_NLS
#undef HAVE_LIBINTL_H
#undef HAVE_LIBREADLINE
#undef HAVE_MPFR
#undef USE_PERSISTENT_MALLOC

]=])
    string(APPEND _cfg "${_cfg_common}")

    if(ARG_TARGET_DOS)
        set(_cfg_dos [=[/* 32-bit Protected-Mode DOS (OpenWatcom / DJGPP) Configuration */
#ifndef AUTO_WIN_MSVC_HAS_AUTOCONF_H
#define AUTO_WIN_MSVC_HAS_AUTOCONF_H 1
#endif
#define GETGROUPS_T int
#define SIZEOF_UNSIGNED_LONG 4
#include <time.h>
#ifdef strftime
#undef strftime
#endif
#define strftime rpl_strftime
size_t rpl_strftime(char *, size_t, const char *, const struct tm *);
#ifdef OPENWATCOM_COMPAT_H
#undef fopen
#undef freopen
#undef remove
#endif
#undef DYNAMIC
#undef HAVE_SOCKETS
#undef HAVE_GETADDRINFO
#undef HAVE_UCHAR_H
#undef HAVE_MBRTOC32
#undef HAVE_C32RTOMB
#undef HAVE_USLEEP
#undef HAVE_TZNAME
#undef HAVE_DECL_TZNAME
#undef HAVE_LANGINFO_CODESET
#undef HAVE_POPEN_H
#undef PIPES_SIMULATED
#define HAVE_SYS_WAIT_H 1

#ifndef __STDC__
#define __STDC__ 1
#endif
#ifdef __WATCOMC__
#define __restrict__
#define restrict
#define inline __inline
#if !defined(__attribute__) && !defined(__clang__) && !defined(__GNUC__)
#define __attribute__(x)
#endif
#define _Noreturn
#endif

#ifndef SIGHUP
#define SIGHUP 1
#endif
#ifndef SIGQUIT
#define SIGQUIT 3
#endif
#ifndef SIGPIPE
#define SIGPIPE 13
#endif
#ifndef SIGKILL
#define SIGKILL 9
#endif
#include <sys/wait.h>
#ifndef WIFEXITED
#define WIFEXITED(w) (((w) & 0xff) == 0)
#endif
#ifndef WIFSIGNALED
#define WIFSIGNALED(w) (((w) & 0x7f) > 0 && (((w) & 0x7f) < 0x7f))
#endif
#ifndef WTERMSIG
#define WTERMSIG(w) ((w) & 0x7f)
#endif

#include <limits.h>
#include <stdbool.h>
#include <sys/stat.h>
#include <fcntl.h>
#if defined(S_IFSOCK) && S_IFSOCK == 0
#undef S_IFSOCK
#endif
#if defined(S_IFLNK) && S_IFLNK == 0
#undef S_IFLNK
#endif
#if defined(S_IFBLK) && S_IFBLK == 0
#undef S_IFBLK
#define S_IFBLK 0060000
#endif
#ifndef fd_set
typedef unsigned int fd_set;
#define FD_ZERO(set) (*(set) = 0)
#define FD_SET(fd, set) (*(set) |= (1U << ((fd) & 31)))
#define FD_ISSET(fd, set) ((*(set) & (1U << ((fd) & 31))) != 0)
#define select(nfds, rfds, wfds, efds, tv) (1)
#endif
#include "custom.h"

#endif /* GAWK_AUTO_WIN_MSVC_CONFIG_H */
]=])
        string(APPEND _cfg "${_cfg_dos}")
    elseif(ARG_TARGET_POSIX)
        set(_cfg_posix [=[/* POSIX Host (macOS / Linux / BSD) Configuration */
#define DYNAMIC 1
#define HAVE_SOCKETS 1
#define HAVE_SOCKADDR_STORAGE 1
#define HAVE_GETADDRINFO 1
#define HAVE_GAI_STRERROR 1
#define HAVE_USLEEP 1
#define HAVE_TZNAME 1
#define HAVE_DECL_TZNAME 1
#define HAVE_STRFTIME 1
#define HAVE_TIMEGM 1
#define HAVE_SYS_WAIT_H 1
#define HAVE_SYS_SOCKET_H 1
#define HAVE_SYS_SELECT_H 1
#define HAVE_SYS_IOCTL_H 1
#define HAVE_TERMIOS_H 1
#define HAVE_NETDB_H 1
#define HAVE_NETINET_IN_H 1
#define HAVE_ARPA_INET_H 1
#define HAVE_DLFCN_H 1
#define HAVE_FNMATCH_H 1
#define HAVE_FNMATCH 1
#define HAVE_MKSTEMP 1
#define HAVE_WAITPID 1
#define HAVE_SIGPROCMASK 1
#define HAVE_ST_BLKSIZE 1
#define HAVE_STRUCT_STAT_ST_BLKSIZE 1
#define PRINTF_HAS_A_FORMAT 1
#define PRINTF_HAS_F_FORMAT 1
#define GETGROUPS_T gid_t
#ifdef __LP64__
#define SIZEOF_UNSIGNED_LONG 8
#else
#define SIZEOF_UNSIGNED_LONG 4
#endif
#undef HAVE_POPEN_H

#include <sys/types.h>
#include <stdlib.h>
#include <limits.h>
#include <stdbool.h>
#include <wchar.h>
#include <wctype.h>
#include "custom.h"

#endif /* GAWK_AUTO_WIN_MSVC_CONFIG_H */
]=])
        string(APPEND _cfg "${_cfg_posix}")
    else()
        set(_cfg_win [=[/* Native Windows (MSVC / clang-cl / MinGW) Configuration */
#define GETGROUPS_T int
#define SIZEOF_UNSIGNED_LONG 4
#define HAVE_POPEN_H 1
#define HAVE_TIMEGM 1
#define DYNAMIC 1
#define HAVE_SOCKETS 1
#define HAVE_SOCKADDR_STORAGE 1
#define HAVE_GETADDRINFO 1
#define HAVE_GAI_STRERROR 1
#define HAVE_USLEEP 1
#define HAVE_TZNAME 1
#define HAVE_DECL_TZNAME 1
#define PRINTF_HAS_A_FORMAT 1
#define PRINTF_HAS_F_FORMAT 1

#ifndef __MINGW32__
#define __MINGW32__ 1
#endif
#ifdef _UCRT
#undef _UCRT
#endif
#ifndef __STDC__
#define __STDC__ 1
#endif

#ifdef _MSC_VER
#define __MINGW32_MAJOR_VERSION 5
#define __restrict__ __restrict
#define restrict __restrict
#define inline __inline
#if !defined(__attribute__) && !defined(__clang__) && !defined(__GNUC__)
#define __attribute__(x)
#endif
#define _Noreturn __declspec(noreturn)
#include <BaseTsd.h>
#ifndef _SSIZE_T_DEFINED
#define _SSIZE_T_DEFINED
typedef SSIZE_T ssize_t;
#endif
#ifndef _MODE_T_DEFINED
#define _MODE_T_DEFINED
#define _MODE_T_DEFINED_
#define _MODE_T_
typedef unsigned int mode_t;
#endif
#ifndef _PID_T_DEFINED
#define _PID_T_DEFINED
typedef int pid_t;
#endif
#ifndef _USECONDS_T_DEFINED
#define _USECONDS_T_DEFINED
typedef unsigned int useconds_t;
#endif
#include <stdio.h>
#include <fcntl.h>
#include <process.h>
#include <time.h>
#ifdef strftime
#undef strftime
#endif
#define strftime rpl_strftime
size_t rpl_strftime(char *, size_t, const char *, const struct tm *);
#ifndef O_NOINHERIT
#define O_NOINHERIT 0x0080
#endif
#ifndef P_WAIT
#define P_WAIT _P_WAIT
#endif
#ifndef P_NOWAIT
#define P_NOWAIT _P_NOWAIT
#endif
#ifndef tzname
#define tzname _tzname
#endif
#ifndef environ
#define environ _environ
#endif
#ifndef isascii
#define isascii __isascii
#endif
#define setenv gawk_w32_setenv
#define unsetenv gawk_w32_unsetenv
#define xmalloc malloc
#endif /* _MSC_VER */

#include <limits.h>
#include <stdbool.h>
#include <wchar.h>
#include <wctype.h>
#ifdef _UCRT
#undef _UCRT
#endif
#include "mbc32.h"
static __inline size_t gawk_safe_mbrtoc32(char32_t *pc32, const char *s, size_t n, mbstate_t *ps) {
    char32_t dummy = 0;
    return mingw_mbrtoc32(pc32 ? pc32 : &dummy, s, n, ps);
}
#undef mbrtoc32
#define mbrtoc32(pc, s, n, ps) gawk_safe_mbrtoc32((pc), (s), (n), (ps))
#undef mbrlen
#define mbrlen(s, n, ps) gawk_safe_mbrtoc32(NULL, (s), (n), (ps))
#define _UCRT 1
#include "custom.h"
#ifndef GAWK_IN_REPLACE_C
#undef _UCRT
#endif

#endif /* GAWK_AUTO_WIN_MSVC_CONFIG_H */
]=])
        string(APPEND _cfg "${_cfg_win}")
    endif()

    set(${ARG_OUTPUT_VAR} "${_cfg}" PARENT_SCOPE)
endfunction()

# -----------------------------------------------------------------------------
# gawk_generate_build_files(
#   GAWK_DIR <dir>
#   OUT_DIR <dir>
#   [TARGET_DOS]
#   [TARGET_POSIX]
# )
# -----------------------------------------------------------------------------
function(gawk_generate_build_files)
    set(_options TARGET_DOS TARGET_POSIX)
    set(_one_value_args GAWK_DIR OUT_DIR)
    set(_multi_value_args "")
    cmake_parse_arguments(ARG "${_options}" "${_one_value_args}" "${_multi_value_args}" ${ARGN})

    if(NOT ARG_GAWK_DIR)
        message(FATAL_ERROR "gawk_generate_build_files: GAWK_DIR is required")
    endif()
    if(NOT ARG_OUT_DIR)
        message(FATAL_ERROR "gawk_generate_build_files: OUT_DIR is required")
    endif()

    get_filename_component(_gawk_abs "${ARG_GAWK_DIR}" ABSOLUTE)
    set(_configure_ac "${_gawk_abs}/configure.ac")
    if(NOT EXISTS "${_configure_ac}")
        message(FATAL_ERROR "configure.ac not found in ${_gawk_abs}")
    endif()

    file(MAKE_DIRECTORY "${ARG_OUT_DIR}")

    file(READ "${_configure_ac}" _ac_text)
    gawk_parse_ac_init("${_ac_text}" _pkg_name _version _bugreport _tarname)

    set(_target_flags "")
    if(ARG_TARGET_DOS)
        list(APPEND _target_flags "TARGET_DOS")
    elseif(ARG_TARGET_POSIX)
        list(APPEND _target_flags "TARGET_POSIX")
    endif()

    gawk_build_config_h(
        PACKAGE_NAME "${_pkg_name}"
        VERSION "${_version}"
        BUGREPORT "${_bugreport}"
        TARNAME "${_tarname}"
        ${_target_flags}
        OUTPUT_VAR _config_h_text
    )
    file(WRITE "${ARG_OUT_DIR}/config.h" "${_config_h_text}")
endfunction()

# -----------------------------------------------------------------------------
# gawk_check_upstream_immutability(<gawk_source_dir>)
# -----------------------------------------------------------------------------
function(gawk_check_upstream_immutability GAWK_SOURCE_DIR)
    gawk_scrub_git_env()
    get_filename_component(_resolved "${GAWK_SOURCE_DIR}" ABSOLUTE)
    if(NOT EXISTS "${_resolved}/.git")
        return()
    endif()
    execute_process(
        COMMAND git -C "${_resolved}" status --porcelain
        RESULT_VARIABLE _git_rc
        OUTPUT_VARIABLE _git_out
        ERROR_VARIABLE _git_err
        OUTPUT_STRIP_TRAILING_WHITESPACE
        ERROR_STRIP_TRAILING_WHITESPACE
    )
    if(NOT _git_rc EQUAL 0)
        message(FATAL_ERROR "git status failed in ${_resolved} (${_git_rc}): ${_git_err}")
    endif()
    if(NOT "${_git_out}" STREQUAL "")
        message(FATAL_ERROR "Upstream gawk checkout is modified:${_GAWK_NL}${_git_out}")
    endif()
endfunction()

# -----------------------------------------------------------------------------
# Script Mode Entry Point (cmake -D... -P cmake/GenerateGawkHeaders.cmake)
#
# Variables supported in script mode:
#   GAWK_DIR             - Path to upstream gawk source directory (required).
#   OUT_DIR              - Output directory for generated headers/sources.
#   TARGET_DOS           - ON/TRUE/1 to generate for 32-bit DOS.
#   TARGET_POSIX         - ON/TRUE/1 to generate for POSIX hosts.
#   FETCH_GAWK           - ON/TRUE/1 to shallow-fetch upstream gawk.
#   GAWK_REV             - Upstream commit SHA or tag when FETCH_GAWK is set.
#   GAWK_REPO_URLS       - Optional semicolon-separated list of repo URLs.
#   GAWK_RETRIES_PER_URL - Optional retry count per URL.
#   GAWK_RETRY_DELAY_SEC - Optional retry delay in seconds.
#   CHECK_UPSTREAM_IMMUTABILITY - ON/TRUE/1 to assert clean git status.
# -----------------------------------------------------------------------------
if(CMAKE_SCRIPT_MODE_FILE AND CMAKE_SCRIPT_MODE_FILE STREQUAL CMAKE_CURRENT_LIST_FILE)
    if(NOT DEFINED GAWK_DIR OR "${GAWK_DIR}" STREQUAL "")
        message(FATAL_ERROR "Error: GAWK_DIR is required")
    endif()
    if(CHECK_UPSTREAM_IMMUTABILITY)
        gawk_check_upstream_immutability("${GAWK_DIR}")
        return()
    endif()
    if((NOT DEFINED OUT_DIR OR "${OUT_DIR}" STREQUAL "") AND NOT FETCH_GAWK)
        message(FATAL_ERROR "Error: OUT_DIR is required unless FETCH_GAWK is specified")
    endif()

    if(FETCH_GAWK)
        set(_fetch_args DEST_DIR "${GAWK_DIR}")
        if(DEFINED GAWK_REV AND NOT "${GAWK_REV}" STREQUAL "")
            list(APPEND _fetch_args COMMIT "${GAWK_REV}")
        endif()
        if(DEFINED GAWK_REPO_URLS)
            list(APPEND _fetch_args REPO_URLS ${GAWK_REPO_URLS})
        endif()
        if(DEFINED GAWK_RETRIES_PER_URL)
            list(APPEND _fetch_args RETRIES_PER_URL "${GAWK_RETRIES_PER_URL}")
        endif()
        if(DEFINED GAWK_RETRY_DELAY_SEC)
            list(APPEND _fetch_args RETRY_DELAY_SEC "${GAWK_RETRY_DELAY_SEC}")
        endif()
        gawk_ensure_source(${_fetch_args})
    endif()

    if(DEFINED OUT_DIR AND NOT "${OUT_DIR}" STREQUAL "")
        set(_gen_args GAWK_DIR "${GAWK_DIR}" OUT_DIR "${OUT_DIR}")
        if(TARGET_DOS)
            list(APPEND _gen_args TARGET_DOS)
        elseif(TARGET_POSIX)
            list(APPEND _gen_args TARGET_POSIX)
        endif()
        gawk_generate_build_files(${_gen_args})
    endif()
endif()
