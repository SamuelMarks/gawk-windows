"""Unit tests for ``cmake/GenerateGawkHeaders.cmake``."""

from __future__ import annotations

import re
import subprocess
from collections.abc import Mapping
from pathlib import Path

from scripts.update_coverage_shields import clean_git_env

REPO_ROOT = Path(__file__).resolve().parent.parent
CMAKE_SCRIPT = REPO_ROOT / "cmake" / "GenerateGawkHeaders.cmake"


def run_cmake_generator(
    *args: str,
    env: Mapping[str, str] | None = None,
) -> subprocess.CompletedProcess[str]:
    """Execute ``cmake/GenerateGawkHeaders.cmake`` in CMake script mode.

    Args:
        *args: Additional ``-DVAR=VALUE`` arguments passed before ``-P``.
        env: Optional environment mapping (defaults to ``clean_git_env()``).

    Returns:
        CompletedProcess containing stdout, stderr, and return code.
    """
    proc_env = clean_git_env() if env is None else dict(env)
    return subprocess.run(
        ["cmake", *args, "-P", str(CMAKE_SCRIPT)],
        env=proc_env,
        capture_output=True,
        text=True,
        check=False,
    )


def test_cmake_generate_windows_and_dos(tmp_path: Path) -> None:
    """Verify ``GenerateGawkHeaders.cmake`` generates expected Windows and DOS build files.

    Args:
        tmp_path: Pytest temporary directory fixture.
    """
    gawk_dir = tmp_path / "gawk"
    pc_dir = gawk_dir / "pc"
    support_dir = gawk_dir / "support"
    pc_dir.mkdir(parents=True)
    support_dir.mkdir(parents=True)

    nl = chr(10)
    tab = chr(9)

    (gawk_dir / "awk.h").write_text(f"/* awk.h */{nl}", encoding="utf-8")
    (gawk_dir / "configure.ac").write_text(
        f"AC_INIT([GNU Awk],[5.4.60],[bug-gawk@gnu.org],[gawk]){nl}",
        encoding="utf-8",
    )
    (pc_dir / "popen.c").write_text(f"/* popen body */{nl}", encoding="utf-8")
    (gawk_dir / "io.c").write_text(f"/* io body */{nl}", encoding="utf-8")
    for hdr in ("langinfo.h", "dlfcn.h", "socket.h", "in.h", "popen.h", "mbc32.h"):
        (pc_dir / hdr).write_text(f"/* {hdr} */{nl}", encoding="utf-8")

    sample_minrx = nl.join(
        [
            "struct QVecInsert {",
            f"{tab}bool newly;",
            f"{tab}NState *newnsp;",
            "};",
            "static QVecInsert foo(QVec *q, size_t k) {",
            "    bool newly = true;",
            "    return LITERAL(QVecInsert) {newly, &q->storage[k]};",
            "}",
            "struct Subexp {",
            f"{tab}NodeList nodes;",
            f"{tab}size_t maxstk;",
            f"{tab}bool hasmin;",
            "};",
            "static Subexp bar(Subexp lh) {",
            "    if (lh.maxstk == 0)",
            "        return LITERAL(Subexp) {{NULL, NULL, 0}, 0, false};",
            "    return LITERAL(Subexp) {lh.nodes, lh.maxstk, lh.hasmin };",
            "}",
            "",
        ]
    )
    (support_dir / "minrx.c").write_text(sample_minrx, encoding="utf-8")

    # 1. Native Windows generation
    out_win = tmp_path / "out_win"
    res_win = run_cmake_generator(f"-DGAWK_DIR={gawk_dir}", f"-DOUT_DIR={out_win}")
    assert res_win.returncode == 0, res_win.stderr
    win_cfg = (out_win / "config.h").read_text(encoding="utf-8")
    assert '#define PACKAGE_STRING "GNU Awk 5.4.60"' in win_cfg
    assert "#define _CRT_DECLARE_NONSTDC_NAMES 1" in win_cfg
    assert "#define DYNAMIC 1" in win_cfg
    assert "#define __MINGW32__ 1" in win_cfg
    assert "#define _UCRT 1" in win_cfg
    assert "typedef unsigned int mode_t;" in win_cfg
    assert "typedef unsigned short mode_t;" not in win_cfg
    assert "#if !defined(__attribute__) && !defined(__clang__) && !defined(__GNUC__)" in win_cfg
    assert [p.name for p in out_win.rglob("*")] == ["config.h"]

    # 2. 32-bit DOS generation
    out_dos = tmp_path / "out_dos"
    res_dos = run_cmake_generator(
        f"-DGAWK_DIR={gawk_dir}",
        f"-DOUT_DIR={out_dos}",
        "-DTARGET_DOS=ON",
    )
    assert res_dos.returncode == 0, res_dos.stderr
    dos_cfg = (out_dos / "config.h").read_text(encoding="utf-8")
    assert "#ifdef OPENWATCOM_COMPAT_H" in dos_cfg
    assert "#undef remove" in dos_cfg
    assert "#undef PIPES_SIMULATED" in dos_cfg
    assert "#undef HAVE_POPEN_H" in dos_cfg
    assert "#undef HAVE_LANGINFO_CODESET" in dos_cfg
    assert "#define HAVE_SYS_WAIT_H 1" in dos_cfg
    assert "#undef DYNAMIC" in dos_cfg
    assert "#undef HAVE_SOCKETS" in dos_cfg
    assert "#include <stdbool.h>" in dos_cfg
    assert [p.name for p in out_dos.rglob("*")] == ["config.h"]

    # 3. POSIX host generation
    out_posix = tmp_path / "out_posix"
    res_posix = run_cmake_generator(
        f"-DGAWK_DIR={gawk_dir}",
        f"-DOUT_DIR={out_posix}",
        "-DTARGET_POSIX=ON",
    )
    assert res_posix.returncode == 0, res_posix.stderr
    posix_cfg = (out_posix / "config.h").read_text(encoding="utf-8")
    assert "#define HAVE_SYS_WAIT_H 1" in posix_cfg
    assert "#undef HAVE_POPEN_H" in posix_cfg
    assert [p.name for p in out_posix.rglob("*")] == ["config.h"]


def write_minrx_fixture(gawk_root: Path) -> Path:
    """Create a self-contained ``support/minrx.c`` fixture exercising C99 compound literals.

    Args:
        gawk_root: Temporary directory root representing an upstream ``gawk`` tree.

    Returns:
        Path to the generated ``support/minrx.c`` source file.
    """
    nl = chr(10)
    tab = chr(9)
    support_dir = gawk_root / "support"
    support_dir.mkdir(parents=True, exist_ok=True)
    (support_dir / "minrx.h").write_text(
        nl.join(
            [
                "#ifndef GAWK_TEST_MINRX_H",
                "#define GAWK_TEST_MINRX_H",
                "#include <stdbool.h>",
                "#include <stddef.h>",
                "#endif",
                "",
            ]
        ),
        encoding="utf-8",
    )
    minrx_path = support_dir / "minrx.c"
    minrx_path.write_text(
        nl.join(
            [
                '#include "minrx.h"',
                "#ifdef __cplusplus",
                "#define LITERAL(TYPE)",
                "#else",
                "#define LITERAL(TYPE) (TYPE)",
                "#endif",
                "typedef size_t NInt;",
                "typedef struct NState { int id; } NState;",
                "typedef struct QVec { NState storage[4]; } QVec;",
                "typedef struct ListNode { struct ListNode *next; NInt nstk; } ListNode;",
                "typedef struct NodeList { ListNode *first; ListNode *last; NInt size; } NodeList;",
                "typedef struct Compile { int flags; } Compile;",
                "typedef struct QVecInsert QVecInsert;",
                "struct QVecInsert {",
                f"{tab}bool newly;",
                f"{tab}NState *newnsp;",
                "};",
                "static QVecInsert qvec_insert(QVec *q, size_t k) {",
                f"{tab}bool newly = (k == 0);",
                f"{tab}return LITERAL(QVecInsert) {{newly, &q->storage[k]}};",
                "}",
                "typedef struct Subexp Subexp;",
                "struct Subexp {",
                f"{tab}NodeList nodes;",
                f"{tab}NInt maxstk;",
                f"{tab}bool hasmin;",
                "};",
                "static Subexp mkrep(Compile *c, Subexp lh, bool opt, bool inf, NInt nstk) {",
                f"{tab}(void)c;",
                f"{tab}(void)opt;",
                f"{tab}(void)inf;",
                f"{tab}for (ListNode *l = lh.nodes.first; l != (ListNode *) NULL; l = l->next)",
                f"{tab}{tab}l->nstk += nstk;",
                f"{tab}return LITERAL(Subexp) {{lh.nodes, lh.maxstk + 2, lh.hasmin}};",
                "}",
                "static Subexp mkrep_braces(Compile *c, Subexp lh, NInt m, NInt n, NInt nstk) {",
                f"{tab}if (n == 0)",
                f"{tab}{tab}return LITERAL(Subexp) {{{{NULL, NULL, 0}}, 0, false}};",
                f"{tab}if (m == 0)",
                (
                    f"{tab}{tab}return mkrep("
                    "c, LITERAL(Subexp) {lh.nodes, lh.maxstk, lh.hasmin}, true, false, nstk);"
                ),
                f"{tab}return LITERAL(Subexp) {{lh.nodes, lh.maxstk, lh.hasmin }};",
                "}",
                "",
            ]
        ),
        encoding="utf-8",
    )
    return minrx_path


def run_watcom_lowering(
    awm_transform_cmake: Path,
    gawk_root: Path,
    minrx_src: Path,
    out_dir: Path,
) -> str:
    """Lower ``minrx_src`` for OpenWatcom DOS via ``AutoWinMsvcTransform.cmake``.

    Args:
        awm_transform_cmake: Path to ``auto-win-msvc/cmake/AutoWinMsvcTransform.cmake``.
        gawk_root: Root directory containing ``support/minrx.c``.
        minrx_src: Path to the input ``minrx.c`` file.
        out_dir: Output directory where lowered sources are written.

    Returns:
        Contents of the lowered ``support/minrx.c`` file.
    """
    nl = chr(10)
    cache_root = out_dir.parent / "_watcom_lowering_cmake"
    proj_dir = cache_root / "proj"
    bld_dir = cache_root / "build"
    proj_dir.mkdir(parents=True, exist_ok=True)
    (proj_dir / "CMakeLists.txt").write_text(
        nl.join(
            [
                "cmake_minimum_required(VERSION 3.24)",
                "project(gawk_test_watcom_lowering LANGUAGES NONE)",
                'set(CMAKE_SYSTEM_NAME "DOS")',
                (
                    "if(NOT DEFINED CDD_C_TRANSFORM_EXECUTABLE"
                    ' OR NOT EXISTS "${CDD_C_TRANSFORM_EXECUTABLE}")'
                ),
                "    foreach(_rel",
                '        "build/_awm_host_cdd_c/build/Release/cdd-c-transform.exe"',
                '        "build/_awm_host_cdd_c/build/cdd-c-transform.exe"',
                '        "build/_awm_host_cdd_c/build/cdd-c-transform"',
                '        "build_host/_awm_host_cdd_c/build/cdd-c-transform"',
                '        "build_msvc_wine/_awm_host_cdd_c/build/cdd-c-transform"',
                '        "build_dos_watcom/_awm_host_cdd_c/build/cdd-c-transform"',
                '        "../cdd-c/build/Release/cdd-c-transform.exe"',
                '        "../cdd-c/build/cdd-c-transform.exe"',
                '        "../cdd-c/build/cdd-c-transform"',
                "    )",
                '        get_filename_component(_cand "${GAWK_REPO_ROOT}/${_rel}" ABSOLUTE)',
                '        if(EXISTS "${_cand}" AND NOT IS_DIRECTORY "${_cand}")',
                "            execute_process(",
                '                COMMAND "${_cand}" --help',
                "                RESULT_VARIABLE _cand_rc",
                "                OUTPUT_QUIET",
                "                ERROR_QUIET",
                "            )",
                "            if(_cand_rc EQUAL 0)",
                (
                    '                set(CDD_C_TRANSFORM_EXECUTABLE "${_cand}"'
                    ' CACHE FILEPATH "Host cdd-c-transform" FORCE)'
                ),
                "                break()",
                "            endif()",
                "        endif()",
                "    endforeach()",
                "endif()",
                'include("${AWM_TRANSFORM_CMAKE}")',
                "auto_win_msvc_transform_sources(",
                "    OUTPUT_VAR _lowered_sources",
                '    OUTPUT_DIR "${LOWER_OUT_DIR}"',
                '    SOURCE_ROOT "${LOWER_SOURCE_ROOT}"',
                '    SOURCES "${LOWER_MINRX_SRC}"',
                '    INCLUDE_DIRS "${LOWER_SOURCE_ROOT}" "${LOWER_SOURCE_ROOT}/support"',
                ")",
                "",
            ]
        ),
        encoding="utf-8",
    )
    proc = subprocess.run(
        [
            "cmake",
            "-S",
            str(proj_dir),
            "-B",
            str(bld_dir),
            f"-DGAWK_REPO_ROOT={REPO_ROOT.as_posix()}",
            f"-DAWM_TRANSFORM_CMAKE={awm_transform_cmake.as_posix()}",
            f"-DLOWER_OUT_DIR={out_dir.as_posix()}",
            f"-DLOWER_SOURCE_ROOT={gawk_root.as_posix()}",
            f"-DLOWER_MINRX_SRC={minrx_src.as_posix()}",
        ],
        env=clean_git_env(),
        capture_output=True,
        text=True,
        check=False,
    )
    assert proc.returncode == 0, f"{proc.stdout}{nl}{proc.stderr}"
    return (out_dir / "support" / "minrx.c").read_text(encoding="utf-8")


def test_minrx_cdd_c_transform_watcom_lowering(tmp_path: Path) -> None:
    """Verify ``AutoWinMsvcTransform.cmake`` lowers ``LITERAL(QVecInsert)`` and ``LITERAL(Subexp)``.

    Args:
        tmp_path: Pytest temporary directory fixture.
    """
    awm_candidates = (
        tmp_path / "nonexistent_AutoWinMsvcTransform.cmake",
        REPO_ROOT / "auto-win-msvc" / "cmake" / "AutoWinMsvcTransform.cmake",
        REPO_ROOT.parent / "auto-win-msvc" / "cmake" / "AutoWinMsvcTransform.cmake",
    )
    awm_transform_cmake = [cand for cand in awm_candidates if cand.is_file()][0]

    fixture_root = tmp_path / "gawk_fixture"
    fallback_minrx = write_minrx_fixture(fixture_root)

    minrx_candidates = (
        tmp_path / "nonexistent_minrx.c",
        REPO_ROOT / "gawk" / "support" / "minrx.c",
        REPO_ROOT / "build" / "_deps" / "gawk_upstream-src" / "support" / "minrx.c",
        REPO_ROOT.parent / "gawk" / "support" / "minrx.c",
        fallback_minrx,
    )
    minrx_src = [cand for cand in minrx_candidates if cand.is_file()][0]

    for idx, src in enumerate((fallback_minrx, minrx_src)):
        lowered = run_watcom_lowering(
            awm_transform_cmake=awm_transform_cmake,
            gawk_root=src.parent.parent,
            minrx_src=src,
            out_dir=tmp_path / f"lowered_{idx}",
        )
        assert "LITERAL(QVecInsert)" not in lowered
        assert "LITERAL(Subexp)" not in lowered
        assert re.search(r"\(\s*QVecInsert\s*\)\s*\{", lowered) is None
        assert re.search(r"\(\s*Subexp\s*\)\s*\{", lowered) is None


def test_upstream_immutability_check(tmp_path: Path) -> None:
    """Verify ``CHECK_UPSTREAM_IMMUTABILITY`` passes on clean repos and fails on dirty repos.

    Args:
        tmp_path: Pytest temporary directory fixture.
    """
    non_git = tmp_path / "non_git_gawk"
    non_git.mkdir()
    res_non_git = run_cmake_generator(
        f"-DGAWK_DIR={non_git}",
        "-DCHECK_UPSTREAM_IMMUTABILITY=ON",
    )
    assert res_non_git.returncode == 0, res_non_git.stderr

    git_dir = tmp_path / "git_gawk"
    git_dir.mkdir()
    subprocess.run(
        ["git", "init", str(git_dir)],
        env=clean_git_env(),
        check=True,
        capture_output=True,
    )
    res_clean = run_cmake_generator(
        f"-DGAWK_DIR={git_dir}",
        "-DCHECK_UPSTREAM_IMMUTABILITY=ON",
    )
    assert res_clean.returncode == 0, res_clean.stderr

    poisoned_env = clean_git_env()
    poisoned_env["GIT_INDEX_FILE"] = str(tmp_path / "foreign_git_index")
    poisoned_env["GIT_DIR"] = str(tmp_path / "foreign_git_dir")
    poisoned_env["GIT_WORK_TREE"] = str(tmp_path)
    poisoned_env["GIT_PREFIX"] = "sub/"
    res_hook_env = run_cmake_generator(
        f"-DGAWK_DIR={git_dir}",
        "-DCHECK_UPSTREAM_IMMUTABILITY=ON",
        env=poisoned_env,
    )
    assert res_hook_env.returncode == 0, res_hook_env.stderr

    (git_dir / "dirty.c").write_text("int dirty = 1;\n", encoding="utf-8")
    res_dirty = run_cmake_generator(
        f"-DGAWK_DIR={git_dir}",
        "-DCHECK_UPSTREAM_IMMUTABILITY=ON",
    )
    assert res_dirty.returncode != 0
    assert "Upstream gawk checkout is modified" in res_dirty.stderr


def test_cmake_fallback_ac_init_and_error_paths(tmp_path: Path) -> None:
    """Verify AC_INIT fallback, already-populated fetch, and script-mode error conditions.

    Args:
        tmp_path: Pytest temporary directory fixture.
    """
    nl = chr(10)

    # Missing GAWK_DIR
    res_no_gawk = run_cmake_generator()
    assert res_no_gawk.returncode != 0
    assert "GAWK_DIR is required" in res_no_gawk.stderr

    # Missing OUT_DIR and FETCH_GAWK
    gawk_dir = tmp_path / "gawk_fallback"
    gawk_dir.mkdir()
    res_no_out = run_cmake_generator(f"-DGAWK_DIR={gawk_dir}")
    assert res_no_out.returncode != 0
    assert "OUT_DIR is required" in res_no_out.stderr

    # Missing configure.ac
    out_dir = tmp_path / "out_fallback"
    res_missing_ac = run_cmake_generator(f"-DGAWK_DIR={gawk_dir}", f"-DOUT_DIR={out_dir}")
    assert res_missing_ac.returncode != 0
    assert "configure.ac not found" in res_missing_ac.stderr

    # Fallback when configure.ac has no AC_INIT match
    (gawk_dir / "awk.h").write_text(f"/* awk.h */{nl}", encoding="utf-8")
    (gawk_dir / "configure.ac").write_text(f"dnl no AC_INIT here{nl}", encoding="utf-8")
    res_fb = run_cmake_generator(
        f"-DGAWK_DIR={gawk_dir}",
        f"-DOUT_DIR={out_dir}",
        "-DFETCH_GAWK=ON",
    )
    assert res_fb.returncode == 0, res_fb.stderr
    cfg_text = (out_dir / "config.h").read_text(encoding="utf-8")
    assert '#define PACKAGE_STRING "GNU Awk 5.4.60"' in cfg_text

    # Fetch failure when pointing at an invalid local repository URL
    empty_dest = tmp_path / "fetch_fail_dest"
    res_fetch_fail = run_cmake_generator(
        f"-DGAWK_DIR={empty_dest}",
        "-DFETCH_GAWK=ON",
        "-DGAWK_REV=deadbeef",
        f"-DGAWK_REPO_URLS={tmp_path / 'nonexistent_repo.git'}",
        "-DGAWK_RETRIES_PER_URL=1",
        "-DGAWK_RETRY_DELAY_SEC=0",
    )
    assert res_fetch_fail.returncode != 0
    assert "Failed to fetch upstream gawk" in res_fetch_fail.stderr


def test_cmakelists_uses_target_scoped_commands() -> None:
    """Verify repository CMake configurations use target_* commands instead of globals."""
    cmake_lists = (REPO_ROOT / "CMakeLists.txt").read_text(encoding="utf-8")
    vagrantfile = (REPO_ROOT / "vagrant" / "dos" / "Vagrantfile").read_text(encoding="utf-8")
    cpack_cfg = (REPO_ROOT / "CPackConfig.cmake").read_text(encoding="utf-8")
    cpack_src_cfg = (REPO_ROOT / "CPackSourceConfig.cmake").read_text(encoding="utf-8")

    forbidden_patterns = (
        r"(?m)^\s*include_directories\s*\(",
        r"(?m)^\s*link_directories\s*\(",
        r"(?m)^\s*link_libraries\s*\(",
        r"(?m)^\s*add_definitions\s*\(",
        r"(?m)^\s*add_compile_definitions\s*\(",
        r"(?m)^\s*add_compile_options\s*\(",
        r"(?m)^\s*add_link_options\s*\(",
        r"(?m)^\s*set_source_files_properties\s*\(",
        r"CMAKE_C_STANDARD",
        r"CMAKE_POLICY_VERSION_MINIMUM",
        r"CMAKE_C_FLAGS_DEBUG",
        r"CMAKE_EXE_LINKER_FLAGS_DEBUG",
        r"FETCHCONTENT_SOURCE_DIR_AUTO-WIN-MSVC",
        r"\bGAWK_VERSION\b",
    )
    for pattern in forbidden_patterns:
        assert re.search(pattern, cmake_lists) is None, f"Forbidden global pattern: {pattern}"

    required_target_commands = (
        "target_sources(",
        "target_include_directories(",
        "target_compile_definitions(",
        "target_compile_options(",
        "target_compile_features(",
        "target_link_options(",
        "target_link_libraries(",
    )
    for cmd in required_target_commands:
        assert cmd in cmake_lists, f"Expected modern {cmd} in CMakeLists.txt"

    assert "CMAKE_C_STANDARD" not in vagrantfile
    assert "${PROJECT_VERSION}" in cpack_cfg
    assert "${PROJECT_VERSION}" in cpack_src_cfg
    assert re.search(r"GIT_TAG\s+master\b", cmake_lists) is not None

    ci_yml = (REPO_ROOT / ".github" / "workflows" / "ci.yml").read_text(encoding="utf-8")
    assert "$PSNativeCommandUseErrorActionPreference = $true" in ci_yml


def test_no_patch_files_or_cmake_string_replace() -> None:
    """Verify zero patch files, PATCH_COMMAND, or CMake string REPLACE/CONFIGURE calls exist."""
    assert list(REPO_ROOT.glob("*.patch")) == []
    assert list(REPO_ROOT.glob("*.diff")) == []
    assert list((REPO_ROOT / "cmake").rglob("*.patch")) == []
    assert list((REPO_ROOT / "cmake").rglob("*.diff")) == []

    forbidden_cmake_mutations = (
        r"\bPATCH_COMMAND\b",
        r"git[ \t]+apply\b",
        r"string[ \t]*\([ \t]*(REGEX[ \t]+)?(REPLACE|CONFIGURE)\b",
        r"file[ \t]*\([ \t]*(WRITE|APPEND)[^)]*\.c\b",
    )
    for cmake_file in (
        REPO_ROOT / "CMakeLists.txt",
        REPO_ROOT / "CPackConfig.cmake",
        REPO_ROOT / "CPackSourceConfig.cmake",
        CMAKE_SCRIPT,
    ):
        text = cmake_file.read_text(encoding="utf-8")
        for pattern in forbidden_cmake_mutations:
            assert re.search(pattern, text) is None, (
                f"Forbidden patch/string mutation {pattern} in {cmake_file.name}"
            )
