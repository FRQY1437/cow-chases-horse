"""Isolated stdlib tests: py -3 -B _maintenance/test_space_guard.py -v.

Only UUID fixtures under space_guard_test are mutated. No real process enumeration,
artifact helper, packager, compact.exe, game, SDK or appdata is invoked. Native
Windows operations are limited to fixture file locks, hardlinks and junctions.
Links are detached non-recursively before removing the fixture; external sentinels
are checked before AND after fake-project removal, then our own UUID is removed.
"""
from __future__ import annotations

import sys
sys.dont_write_bytecode = True

import contextlib
import copy
import ctypes
from datetime import datetime, timezone
import importlib.util
import io
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import time
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch
import uuid

HERE = Path(__file__).absolute().parent
SPEC = importlib.util.spec_from_file_location('_isolated_space_guard', HERE / 'space_guard.py')
sg = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = sg
SPEC.loader.exec_module(sg)
REAL_STAT = Path.stat
REAL_RUN = subprocess.run
GIB = sg.GIB


def metadata(info, **changes):
    names = ('st_mode', 'st_ino', 'st_dev', 'st_nlink', 'st_uid', 'st_gid',
             'st_size', 'st_atime', 'st_mtime', 'st_ctime', 'st_atime_ns',
             'st_mtime_ns', 'st_ctime_ns', 'st_birthtime', 'st_birthtime_ns',
             'st_file_attributes', 'st_reparse_tag')
    values = {name: getattr(info, name) for name in names if hasattr(info, name)}
    values.update(changes)
    return SimpleNamespace(**values)


class Fixture(unittest.TestCase):
    def setUp(self):
        self.container = HERE / 'space_guard_test' / uuid.uuid4().hex
        self.root = self.container / 'fake-project'
        self.external = self.container / 'external-guard'
        self.links = []
        self.root.mkdir(parents=True)
        (self.root / '_maintenance').mkdir()
        shutil.copyfile(HERE / 'space_guard_policy.json', self.root / '_maintenance' / sg.POLICY_NAME)
        self.put('godot/project.godot', b'; tiny fake project, never execute\n')
        self.put('godot/_verification/build_artifact_retention.ps1', b'# dummy never invoke\n')
        self.put('godot/source.c', b'const int preserve_source = 1;\n')
        self.put('godot/settings.cfg', b'user_setting=true\n')
        self.put('_godot_build/sdk/src/temp/sdk.o', b'outside cache whitelist SDK\n')
        self.external.mkdir()
        self.guard_paths = []
        for relative in ('Desktop/personal.txt', 'AppData/game/save.dat', 'SDK/src/temp/guard.o'):
            path = self.external / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(('untouched:' + relative).encode())
            self.guard_paths.append((path, path.read_bytes()))
        self.now = time.time() + 14 * 86400
        self.calls = []
        self.artifact_rows = []
        self.process = sg.ProcessState([])
        self.stack = contextlib.ExitStack()
        self.stack.enter_context(patch.object(sg.subprocess, 'run', side_effect=AssertionError('real subprocess forbidden')))
        self.stack.enter_context(patch.object(sg, 'filesystem', return_value='NTFS'))
        self.stack.enter_context(patch.object(sg, 'stored_size', side_effect=lambda p: p.stat().st_size))
        self.disk = self.stack.enter_context(patch.object(sg.shutil, 'disk_usage', return_value=SimpleNamespace(free=100 * GIB)))
        self.guard = sg.SpaceGuard(self.root, process_reader=lambda: self.process,
                                  artifact_runner=self.artifact_runner, now=lambda: self.now)

    def artifact_runner(self, root, policy, apply, protect_paths):
        self.assertEqual(Path(root), self.root)
        self.calls.append((apply, list(protect_paths)))
        return copy.deepcopy(self.artifact_rows)

    def put(self, relative, content=b'x'):
        path = self.root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
        return path

    def shader(self, name='0123456789abcdef.cache'):
        return self.put('godot/.godot/shader_cache/' + name, b'shader-cache')

    def zig(self, name='old.o'):
        return self.put('_godot_build/_native_tools/zig_cache/' + name, b'zig-cache')

    def artifact(self, name='release_one', kind='Release', files=('cow_chase_horse_godot.exe', 'cow_chase_horse_godot.pck')):
        root = self.root / 'godot/_package' / name
        for filename in files:
            self.put((root / filename).relative_to(self.root), b'fake-build')
        self.artifact_rows.append({'Kind': kind, 'Path': str(root), 'Action': 'Keep', 'Reason': 'fake recognized artifact'})
        return root

    def stat_patch(self, overrides):
        normalized = {os.path.normcase(os.path.abspath(p)): value for p, value in overrides.items()}
        def replacement(path, *args, **kwargs):
            info = REAL_STAT(path, *args, **kwargs)
            changes = normalized.get(os.path.normcase(os.path.abspath(path)))
            return metadata(info, **changes) if changes is not None else info
        return patch.object(Path, 'stat', replacement)

    def snapshot(self, root=None):
        result = {}
        root = root or self.root
        for folder, dirs, files in os.walk(root, followlinks=False):
            dirs[:] = [name for name in dirs if not sg.is_link(Path(folder) / name)]
            for name in dirs:
                result[str((Path(folder) / name).relative_to(root)) + '/'] = None
            for name in files:
                path = Path(folder) / name
                result[path.relative_to(root).as_posix()] = (path.read_bytes(), path.stat().st_mtime_ns)
        return result

    def fake_scan(self, *, logical=0, stored=0, artifacts=0, errors=None):
        return {'logical_bytes': logical, 'stored_bytes': stored, 'artifact_bytes': artifacts,
                'files': 1, 'top': [], 'errors': errors or [], 'skipped_links': 0}

    def report(self):
        return {'managed_by': sg.OWNER, 'report_schema': 1, 'status': 'ok', 'warnings': [], 'critical': []}

    def junction(self, path, target):
        if os.name != 'nt':
            self.skipTest('junction requires Windows')
        path.parent.mkdir(parents=True, exist_ok=True)
        result = REAL_RUN(['cmd.exe', '/d', '/c', 'mklink', '/J', str(path), str(target)],
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=False)
        if result.returncode:
            self.skipTest('fixture junction unavailable: ' + result.stderr.decode(errors='replace'))
        self.links.append(path)
        return path

    def detach_links(self):
        # Explicitly never rmtree a reparse point, including links discovered during a test.
        links = list(self.links)
        for folder, dirs, files in os.walk(self.root, followlinks=False):
            for name in list(dirs):
                path = Path(folder) / name
                if sg.is_link(path):
                    links.append(path)
                    dirs.remove(name)
            for name in files:
                path = Path(folder) / name
                if sg.is_link(path):
                    links.append(path)
        for path in sorted(set(links), key=lambda p: len(str(p)), reverse=True):
            if path.is_symlink():
                path.unlink()
            elif path.exists():
                os.rmdir(path)

    def tearDown(self):
        self.stack.close()
        try:
            for path, expected in self.guard_paths:
                self.assertEqual(path.read_bytes(), expected, 'external sentinel changed')
        finally:
            # Detach first even when a sentinel assertion fails; if detaching fails,
            # intentionally do not attempt recursive deletion around that failure.
            self.detach_links()
            if self.root.exists():
                shutil.rmtree(self.root)
            try:
                for path, expected in self.guard_paths:
                    self.assertEqual(path.read_bytes(), expected, 'external guard not preserved while deleting project')
            finally:
                # These external sentinels are our own fixture, not real user directories.
                if self.container.exists():
                    shutil.rmtree(self.container)
                base = HERE / 'space_guard_test'
                try:
                    base.rmdir()
                except OSError:
                    pass


class PolicyTests(Fixture):
    def check_bad(self, section, field, value):
        data = copy.deepcopy(self.guard.policy)
        if section is None:
            data[field] = value
        else:
            data[section][field] = value
        path = self.root / '_maintenance' / sg.POLICY_NAME
        path.write_text(json.dumps(data), encoding='utf-8')
        with self.assertRaises(sg.GuardError) as caught:
            sg.load_policy(path)
        self.assertEqual(caught.exception.code, 2)

    def test_policy_copy_defaults(self):
        self.assertEqual(self.guard.policy['caches']['max_bytes_per_run'], 256 * 1024**2)
        self.assertEqual(self.guard.policy['compression']['max_bytes_per_run'], 512 * 1024**2)
        self.assertEqual(self.guard.policy['reports']['keep'], 5)

    def test_threshold_order_rejected(self):
        self.check_bad('thresholds', 'project_warn_gib', 8)

    def test_free_threshold_order_rejected(self):
        self.check_bad('thresholds', 'warn_free_gib', 3)

    def test_missing_section_rejected(self):
        data = copy.deepcopy(self.guard.policy)
        del data['compression']
        path = self.root / '_maintenance' / sg.POLICY_NAME
        path.write_text(json.dumps(data), encoding='utf-8')
        with self.assertRaises(sg.GuardError): sg.load_policy(path)

    def test_top_level_list_rejected(self):
        path = self.root / '_maintenance' / sg.POLICY_NAME
        path.write_text('[]', encoding='utf-8')
        with self.assertRaises(sg.GuardError): sg.load_policy(path)

    def test_invalid_json_rejected(self):
        path = self.root / '_maintenance' / sg.POLICY_NAME
        path.write_text('{broken', encoding='utf-8')
        with self.assertRaises(sg.GuardError): sg.load_policy(path)

    def test_policy_64kib_limit_rejected(self):
        path = self.root / '_maintenance' / sg.POLICY_NAME
        path.write_text(json.dumps(self.guard.policy) + ' ' * 65537, encoding='utf-8')
        with self.assertRaises(sg.GuardError) as caught: sg.load_policy(path)
        self.assertEqual(caught.exception.code, 2)

    def test_policy_hardlink_rejected(self):
        path = self.root / '_maintenance' / sg.POLICY_NAME
        os.link(path, self.external / 'SDK/policy-guard.json')
        with self.assertRaises(sg.GuardError) as caught: sg.load_policy(path)
        self.assertEqual(caught.exception.code, 2)

    def test_policy_directory_rejected(self):
        with self.assertRaises(sg.GuardError): sg.load_policy(self.root / '_maintenance')

    def test_policy_reparse_ancestry_rejected(self):
        link = self.junction(self.root / 'linked-policy-dir', self.root / '_maintenance')
        with self.assertRaises(sg.GuardError): sg.load_policy(link / sg.POLICY_NAME)

    def test_exact_lower_and_upper_integer_bounds_accepted(self):
        data = copy.deepcopy(self.guard.policy)
        bounds = {'retention': {'backups': (1, 10), 'releases': (1, 10), 'previous': (1, 10), 'stale_hours': (24, 8760)},
                  'caches': {'min_age_days': (1, 365), 'max_bytes_per_run': (1048576, 4 * GIB)},
                  'reports': {'keep': (1, 20)},
                  'compression': {'min_bytes': (4096, GIB), 'max_bytes_per_run': (1048576, 4 * GIB)}}
        path = self.root / '_maintenance' / sg.POLICY_NAME
        for index in (0, 1):
            for section, fields in bounds.items():
                for field, pair in fields.items(): data[section][field] = pair[index]
            path.write_text(json.dumps(data), encoding='utf-8')
            self.assertEqual(sg.load_policy(path), data)


def add_policy_cases():
    cases = [
        ('schema_bool', None, 'schema_version', True),
        ('schema_float', None, 'schema_version', 1.0),
        ('unknown_top', None, 'unexpected', 1),
        ('unknown_nested', 'caches', 'unexpected', 1),
        ('backup_zero', 'retention', 'backups', 0),
        ('previous_zero', 'retention', 'previous', 0),
        ('release_zero', 'retention', 'releases', 0),
        ('backup_bool', 'retention', 'backups', True),
        ('backup_float', 'retention', 'backups', 2.0),
        ('backup_string', 'retention', 'backups', '2'),
        ('backup_over_limit', 'retention', 'backups', 11),
        ('stale_under_24', 'retention', 'stale_hours', 23),
        ('stale_over_limit', 'retention', 'stale_hours', 8761),
        ('age_zero', 'caches', 'min_age_days', 0),
        ('age_bool', 'caches', 'min_age_days', True),
        ('age_over_limit', 'caches', 'min_age_days', 366),
        ('cache_budget_small', 'caches', 'max_bytes_per_run', 1048575),
        ('cache_budget_large', 'caches', 'max_bytes_per_run', 4 * GIB + 1),
        ('report_zero', 'reports', 'keep', 0),
        ('report_large', 'reports', 'keep', 21),
        ('compression_min_small', 'compression', 'min_bytes', 4095),
        ('compression_min_large', 'compression', 'min_bytes', GIB + 1),
        ('compression_budget_small', 'compression', 'max_bytes_per_run', 1048575),
        ('compression_budget_large', 'compression', 'max_bytes_per_run', 4 * GIB + 1),
        ('threshold_bool', 'thresholds', 'min_free_gib', True),
        ('threshold_nan', 'thresholds', 'min_free_gib', float('nan')),
        ('threshold_infinity', 'thresholds', 'min_free_gib', float('inf')),
        ('threshold_zero', 'thresholds', 'min_free_gib', 0),
        ('threshold_negative', 'thresholds', 'min_free_gib', -1),
        ('threshold_over_limit', 'thresholds', 'min_free_gib', 1024.01),
        ('threshold_string', 'thresholds', 'min_free_gib', '4'),
    ]
    for name, section, field, value in cases:
        def test(self, section=section, field=field, value=value):
            self.check_bad(section, field, value)
        setattr(PolicyTests, 'test_reject_' + name, test)


add_policy_cases()


class AuditTests(Fixture):
    def test_default_audit_entirely_readonly(self):
        self.shader()
        before = self.snapshot()
        report, code = self.guard.run('audit')
        self.assertEqual(code, 0)
        self.assertEqual(report['status'], 'ok')
        self.assertEqual(self.snapshot(), before)
        self.assertFalse(self.calls)
        self.assertFalse((self.root / '_maintenance/.space_guard.lock').exists())

    def test_clean_preview_entirely_readonly(self):
        self.shader()
        before = self.snapshot()
        report, code = self.guard.run('clean')
        self.assertEqual(code, 0)
        self.assertEqual(self.calls, [(False, [])])
        self.assertEqual(report['cleanup']['actions'][0]['Action'], 'WouldRemove')
        self.assertEqual(self.snapshot(), before)
        self.assertFalse((self.root / '_maintenance/space_guard_reports').exists())

    def test_main_no_subcommand_defaults_readonly_audit(self):
        before = self.snapshot()
        with patch.object(sg, 'SpaceGuard', return_value=self.guard), patch.object(sys.stdin, 'isatty', return_value=False), contextlib.redirect_stdout(io.StringIO()):
            code = sg.main(['--root', str(self.root)])
        self.assertEqual(code, 0)
        self.assertEqual(self.snapshot(), before)

    def test_scan_does_not_follow_real_windows_junction(self):
        link = self.junction(self.root / 'godot/linked_sdk', self.external / 'SDK')
        scanned = sg.scan_tree(self.root)
        self.assertGreaterEqual(scanned['skipped_links'], 1)
        expected = sum(p.stat().st_size for p in self.root.rglob('*') if p.is_file() and not p.is_relative_to(link))
        self.assertEqual(scanned['logical_bytes'], expected)

    def test_scan_link_root_rejected(self):
        link = self.junction(self.root / 'godot/linked_sdk', self.external / 'SDK')
        with self.assertRaises(sg.GuardError): sg.scan_tree(link)

    def test_walk_oserror_collected(self):
        def broken_walk(root, followlinks=False, onerror=None):
            onerror(PermissionError('mock access denied'))
            return iter(())
        with patch.object(sg.os, 'walk', side_effect=broken_walk):
            result = sg.scan_tree(self.root)
        self.assertIn('mock access denied', result['errors'][0])

    def test_stored_size_error_blocks_audit(self):
        with patch.object(sg, 'stored_size', side_effect=OSError('mock inaccessible file')):
            report = self.guard.audit()
        self.assertEqual(report['status'], 'blocked')
        self.assertTrue(report['project']['errors'])

    def test_disk_usage_error_blocks_audit(self):
        self.disk.side_effect = OSError('mock disk error')
        self.assertEqual(self.guard.audit()['status'], 'blocked')

    def test_logical_quota_not_compressed_stored_bytes(self):
        with patch.object(sg, 'scan_tree', return_value=self.fake_scan(logical=8 * GIB, stored=1)):
            report = self.guard.audit()
        self.assertEqual(report['status'], 'blocked')
        self.assertTrue(any('逻辑' in x for x in report['critical']))

    def test_project_warning_not_stop(self):
        with patch.object(sg, 'scan_tree', return_value=self.fake_scan(logical=4 * GIB)):
            report = self.guard.audit()
        self.assertEqual(report['status'], 'warning')
        self.assertFalse(report['critical'])

    def test_artifact_warning_and_stop_boundaries(self):
        for size, status in ((int(1.5 * GIB), 'warning'), (3 * GIB, 'blocked')):
            with self.subTest(size=size), patch.object(sg, 'scan_tree', return_value=self.fake_scan(artifacts=size)):
                self.assertEqual(self.guard.audit()['status'], status)

    def test_reserve_1point5_free_5point5_exact_boundary(self):
        self.disk.return_value = SimpleNamespace(free=int(5.5 * GIB))
        report = self.guard.audit(1.5)
        self.assertEqual(report['status'], 'warning')
        self.assertFalse(report['critical'])

    def test_reserve_1point5_free_below_5point5_blocks(self):
        self.disk.return_value = SimpleNamespace(free=int(5.5 * GIB) - 1)
        self.assertEqual(self.guard.audit(1.5)['status'], 'blocked')

    def test_free_warn_exact_10gib_no_warning(self):
        self.disk.return_value = SimpleNamespace(free=10 * GIB)
        self.assertEqual(self.guard.audit()['status'], 'ok')

    def test_free_min4_exact_boundary_and_one_byte_below(self):
        for free, status in ((4 * GIB, 'warning'), (4 * GIB - 1, 'blocked')):
            self.disk.return_value = SimpleNamespace(free=free)
            with self.subTest(free=free):
                self.assertEqual(self.guard.audit()['status'], status)

    def test_reserve_contributes_to_project_and_artifact_stop(self):
        data = self.fake_scan(logical=int(6.5 * GIB), artifacts=int(1.5 * GIB))
        with patch.object(sg, 'scan_tree', return_value=data):
            report = self.guard.audit(1.5)
        self.assertEqual(report['status'], 'blocked')
        self.assertEqual(len(report['critical']), 2)

    def test_reserve_invalid_values(self):
        for value in (-1, 20.01, float('nan'), float('inf')):
            with self.subTest(value=value), self.assertRaises(sg.GuardError): self.guard.audit(value)

    def test_external_desktop_exact_previous_marker_audit_only(self):
        desktop = self.external / 'Desktop'
        output = desktop / 'Game'
        output.mkdir()
        (output / 'build.pck').write_bytes(b'owned-output')
        good = desktop / 'Game.previous.b20260101_010203_1'
        good.mkdir()
        marker = {'schemaVersion': 1, 'managedBy': 'cow_chase_horse.build_package', 'kind': 'release',
                  'tag': 'b20260101_010203_1', 'publishedUtc': '2026-01-01T01:02:03Z'}
        (good / '.build-artifact.json').write_text(json.dumps(marker), encoding='utf-8')
        (good / 'build.pck').write_bytes(b'owned-previous')
        for name in ('Game.previous.b20260102_010203_1', 'Game.previous.NOT_A_TAG', 'Another.previous.b20260101_010203_1'):
            folder = desktop / name
            folder.mkdir()
            (folder / 'personal.txt').write_bytes(b'do-not-delete')
        before = self.snapshot(self.external)
        report = self.guard.audit(output_dir=output)
        self.assertEqual(report['external_output']['managed_folders'], 2)
        self.assertEqual(report['external_output']['mode'], 'audit_only')
        self.assertEqual(report['external_output']['logical_bytes'], sg.scan_tree(output)['logical_bytes'] + sg.scan_tree(good)['logical_bytes'])
        self.assertEqual(self.snapshot(self.external), before)
        self.assertFalse(self.calls)

    def test_external_bad_marker_not_owned(self):
        folder = self.external / 'Desktop/Game.previous.b20260101_010203_1'
        folder.mkdir()
        (folder / '.build-artifact.json').write_text('{bad', encoding='utf-8')
        report = self.guard.audit(output_dir=self.external / 'Desktop/Game')
        self.assertEqual(report['external_output']['managed_folders'], 0)

    def check_malformed_marker_readonly(self, value):
        folder = self.external / 'Desktop/Game.previous.b20260101_010203_1'
        folder.mkdir()
        marker = folder / '.build-artifact.json'
        marker.write_text(json.dumps(value), encoding='utf-8')
        (folder / 'personal.cfg').write_bytes(b'unknown-release-do-not-touch')
        self.assertFalse(sg.valid_release_marker(folder))
        before_external = self.snapshot(self.external)
        before_project = self.snapshot()
        output = self.external / 'Desktop/Game'
        for mode in ('audit', 'clean'):
            report, code = self.guard.run(mode, output_dir=output)
            self.assertEqual(code, 0)
            self.assertEqual(report['external_output']['managed_folders'], 0)
            self.assertEqual(report['external_output']['mode'], 'audit_only')
        self.assertEqual(self.snapshot(self.external), before_external)
        self.assertEqual(self.snapshot(), before_project)
        self.assertEqual(self.calls, [(False, [])])
        self.assertFalse((self.root / '_maintenance/.space_guard.lock').exists())
        self.assertFalse((self.root / '_maintenance/space_guard_reports').exists())

    def malformed_marker(self, **changes):
        marker = {'schemaVersion': 1, 'managedBy': 'cow_chase_horse.build_package', 'kind': 'release',
                  'tag': 'b20260101_010203_1', 'publishedUtc': '2026-01-01T01:02:03Z'}
        marker.update(changes)
        return marker

    def test_external_marker_json_list_unknown_readonly(self):
        self.check_malformed_marker_readonly([])

    def test_external_marker_integer_published_utc_unknown_readonly(self):
        self.check_malformed_marker_readonly(self.malformed_marker(publishedUtc=123))

    def test_external_marker_bool_published_utc_unknown_readonly(self):
        self.check_malformed_marker_readonly(self.malformed_marker(publishedUtc=True))

    def test_external_marker_null_published_utc_unknown_readonly(self):
        self.check_malformed_marker_readonly(self.malformed_marker(publishedUtc=None))

    def test_external_marker_bool_schema_unknown_readonly(self):
        self.check_malformed_marker_readonly(self.malformed_marker(schemaVersion=True))


class ProcessStateTests(unittest.TestCase):
    def test_direct_py_launcher_parent_exempt(self):
        processes = [{'pid': 100, 'parent_pid': 90, 'name': 'python.exe'},
                     {'pid': 90, 'parent_pid': 80, 'name': 'py.exe'},
                     {'pid': 80, 'parent_pid': 0, 'name': 'explorer.exe'}]
        with patch.object(sg.os, 'getpid', return_value=100):
            self.assertEqual(sg.ProcessState(processes).busy, [])

    def test_continuous_py_launcher_ancestor_chain_exempt(self):
        processes = [{'pid': 100, 'parent_pid': 90, 'name': 'python.exe'},
                     {'pid': 90, 'parent_pid': 80, 'name': 'PY.EXE'},
                     {'pid': 80, 'parent_pid': 70, 'name': 'py'},
                     {'pid': 70, 'parent_pid': 0, 'name': 'powershell.exe'}]
        with patch.object(sg.os, 'getpid', return_value=100):
            self.assertEqual(sg.ProcessState(processes).busy, [])

    def test_unrelated_launcher_and_python_remain_busy(self):
        processes = [{'pid': 100, 'parent_pid': 90, 'name': 'python.exe'},
                     {'pid': 90, 'parent_pid': 0, 'name': 'py.exe'},
                     {'pid': 200, 'parent_pid': 0, 'name': 'py.exe'},
                     {'pid': 201, 'parent_pid': 0, 'name': 'python.exe'}]
        with patch.object(sg.os, 'getpid', return_value=100):
            self.assertEqual(sg.ProcessState(processes).busy, ['py.exe', 'python.exe'])

    def test_parent_python_not_exempt_nor_its_launcher(self):
        processes = [{'pid': 100, 'parent_pid': 90, 'name': 'python.exe'},
                     {'pid': 90, 'parent_pid': 80, 'name': 'python.exe'},
                     {'pid': 80, 'parent_pid': 0, 'name': 'py.exe'}]
        with patch.object(sg.os, 'getpid', return_value=100):
            self.assertEqual(sg.ProcessState(processes).busy, ['python.exe', 'py.exe'])

    def test_missing_current_process_keeps_launchers_busy(self):
        with patch.object(sg.os, 'getpid', return_value=100):
            self.assertEqual(sg.ProcessState([{'pid': 90, 'parent_pid': 0, 'name': 'py.exe'}]).busy, ['py.exe'])

    def test_launcher_parent_cycle_terminates(self):
        processes = [{'pid': 100, 'parent_pid': 90, 'name': 'python.exe'},
                     {'pid': 90, 'parent_pid': 80, 'name': 'py.exe'},
                     {'pid': 80, 'parent_pid': 90, 'name': 'py.exe'}]
        with patch.object(sg.os, 'getpid', return_value=100):
            self.assertEqual(sg.ProcessState(processes).busy, [])

    def test_tools_and_game_names_protected_case_insensitive(self):
        names = ['Godot_v4.exe', 'cow_chase_horse_godot.exe', 'pythonw.exe', 'zig.exe',
                 'clang++.exe', 'gcc.exe', 'g++.exe', 'cl.exe', 'link.exe', 'lld-link.exe', 'msbuild.exe', 'scons.exe']
        processes = [{'pid': 900000 + index, 'name': name} for index, name in enumerate(names)]
        self.assertEqual(sg.ProcessState(processes).busy, names)

    def test_process_error_overrides_empty_snapshot(self):
        state = sg.ProcessState([], 'mock denied')
        self.assertTrue(state.busy)
        self.assertTrue(state.uncertain_binary)

    def fake_kernel(self):
        kernel = Mock()
        kernel.CreateToolhelp32Snapshot.return_value = 777
        kernel.OpenProcess.return_value = 0
        kernel.Process32NextW.return_value = 0
        def first(snapshot, pointer):
            entry = pointer._obj
            entry.pid = 900001
            entry.parent = 900000
            entry.name = 'cow_chase_horse_godot.exe'
            return 1
        kernel.Process32FirstW.side_effect = first
        return kernel

    def test_mock_native_enumeration_midstream_error_failclosed(self):
        if os.name != 'nt': self.skipTest('Windows native enumeration protocol')
        kernel = self.fake_kernel()
        with patch.object(sg, 'KERNEL', kernel), patch.object(sg.ctypes, 'get_last_error', return_value=5):
            state = sg.running_processes()
        self.assertTrue(state.error)
        self.assertTrue(state.busy)
        self.assertTrue(state.uncertain_binary)
        kernel.CloseHandle.assert_called_once_with(777)

    def test_mock_native_enumeration_normal_end_preserves_parent_pid(self):
        if os.name != 'nt': self.skipTest('Windows native enumeration protocol')
        kernel = self.fake_kernel()
        with patch.object(sg, 'KERNEL', kernel), patch.object(sg.ctypes, 'get_last_error', return_value=18):
            state = sg.running_processes()
        self.assertEqual(state.error, '')
        self.assertEqual(state.processes[0]['parent_pid'], 900000)
        self.assertEqual(state.processes[0]['path'], '')
        self.assertTrue(state.uncertain_binary)
        kernel.CloseHandle.assert_called_once_with(777)


class CacheTests(Fixture):
    def test_exact_whitelist_and_extension_allowlist(self):
        allowed = [self.shader(), self.put('_godot_build/_tools/__pycache__/helper.cpython-312.pyc'),
                   self.put('godot/_verification/__pycache__/helper.pyc')]
        allowed += [self.zig('object' + extension) for extension in ('.o', '.obj', '.a', '.lib', '.cache', '.pdb')]
        allowed += [self.put('_godot_build/_native_tools/zig_temp/test.o')]
        denied = [self.shader('human.cache'), self.shader('0123456789abcdef.res'), self.zig('source.c'),
                  self.zig('settings.cfg'), self.zig('unknown.txt'), self.zig('archive.res'),
                  self.put('godot/.godot/imported/cache.o'), self.put('godot/snapshots/data.cache'),
                  self.put('_godot_build/sdk/src/temp/more.o'), self.put('godot/save.dat')]
        plan, _ = self.guard.cache_plan()
        self.assertEqual({Path(row['path']) for row in plan}, set(allowed))
        self.guard.clean(True)
        self.assertTrue(all(not path.exists() for path in allowed))
        self.assertTrue(all(path.exists() for path in denied))

    def test_nested_sdk_source_snapshot_dirs_preserved(self):
        guarded = [self.zig(name) for name in ('sdk/src/temp/inside.o', 'src/source.o', 'snapshots/restore.cache')]
        plan, _ = self.guard.cache_plan()
        self.assertFalse(any(Path(row['path']) in guarded for row in plan), 'do not infer nested SDK/source/snapshot content is regenerable')

    def test_recent_mtime_skipped(self):
        path = self.shader()
        os.utime(path, (self.now, self.now))
        self.assertEqual(self.guard.cache_plan()[0], [])

    def test_recent_birthtime_skipped_even_with_old_mtime(self):
        path = self.shader()
        with self.stat_patch({path: {'st_mtime': self.now - 30 * 86400, 'st_birthtime': self.now - 1}}):
            self.assertEqual(self.guard.cache_plan()[0], [])

    def test_old_birthtime_and_mtime_selected(self):
        path = self.shader()
        with self.stat_patch({path: {'st_mtime': self.now - 8 * 86400, 'st_birthtime': self.now - 8 * 86400}}):
            self.assertEqual(len(self.guard.cache_plan()[0]), 1)

    def test_age_exact_cutoff_skipped(self):
        path = self.shader()
        cutoff = self.now - self.guard.policy['caches']['min_age_days'] * 86400
        with self.stat_patch({path: {'st_mtime': cutoff, 'st_birthtime': cutoff}}):
            self.assertEqual(self.guard.cache_plan()[0], [])

    def test_future_time_skipped(self):
        path = self.shader()
        with self.stat_patch({path: {'st_mtime': self.now + 1, 'st_birthtime': self.now - 10 * 86400}}):
            self.assertEqual(self.guard.cache_plan()[0], [])

    def test_real_new_birthtime_skipped_with_current_clock(self):
        self.shader()
        self.now = time.time()
        self.assertEqual(self.guard.cache_plan()[0], [])

    def test_256mib_budget_virtual_metadata(self):
        files = [self.zig(str(index) + '.o') for index in range(3)]
        overrides = {path: {'st_size': 128 * 1024**2, 'st_mtime_ns': index, 'st_mtime': 1, 'st_birthtime': 1} for index, path in enumerate(files)}
        with self.stat_patch(overrides):
            plan, _ = self.guard.cache_plan()
        self.assertEqual(sum(row['bytes'] for row in plan), 256 * 1024**2)
        self.assertEqual([Path(row['path']) for row in plan], files[:2])

    def test_oversized_cache_skipped_smaller_cache_still_selected(self):
        big, small = self.zig('a.o'), self.zig('b.o')
        with self.stat_patch({big: {'st_size': 256 * 1024**2 + 1}}):
            plan, _ = self.guard.cache_plan()
        self.assertEqual([Path(row['path']) for row in plan], [small])

    def test_busy_godot_skips_all_cache(self):
        self.shader()
        self.process = sg.ProcessState([{'pid': 900001, 'name': 'Godot.exe', 'path': ''}])
        plan, notes = self.guard.cache_plan()
        self.assertEqual(plan, [])
        self.assertTrue(notes)
        self.assertEqual(self.guard.clean(True)['actions'][0]['Action'], 'Skipped')
        self.assertEqual(self.calls[0][0], False)

    def test_unobservable_game_skips_cache_artifacts(self):
        path = self.shader()
        self.process = sg.ProcessState([{'pid': 44140, 'name': 'cow_chase_horse_godot.exe', 'path': ''}])
        result = self.guard.clean(True)
        self.assertTrue(path.exists())
        self.assertEqual(self.calls[0][0], False)
        self.assertFalse(result['errors'])

    def test_another_python_skips_cache(self):
        self.shader()
        self.process = sg.ProcessState([{'pid': 900001, 'name': 'python.exe', 'path': 'mock-python'}])
        self.assertEqual(self.guard.cache_plan()[0], [])

    def test_another_python_never_applies_artifact_helper(self):
        self.process = sg.ProcessState([{'pid': 900001, 'name': 'python.exe', 'path': 'mock-python'}])
        self.guard.clean(True)
        self.assertFalse(self.calls[0][0], 'another Python may build; skip artifact mutation as well')

    def test_process_enumeration_error_allskip(self):
        self.shader()
        self.process = sg.ProcessState([], 'mock process access error')
        self.assertEqual(self.guard.cache_plan()[0], [])
        self.guard.clean(True)
        self.assertFalse(self.calls[0][0])

    def test_own_python_not_busy(self):
        self.process = sg.ProcessState([{'pid': os.getpid(), 'name': 'python.exe', 'path': 'self'}])
        self.shader()
        self.assertEqual(len(self.guard.cache_plan()[0]), 1)

    def test_changed_file_after_planning_not_removed(self):
        path = self.shader()
        original = self.guard.cache_plan
        def raced_plan():
            result = original()
            path.write_bytes(b'changed cache identity')
            return result
        with patch.object(self.guard, 'cache_plan', side_effect=raced_plan):
            result = self.guard.clean(True)
        self.assertTrue(path.exists())
        self.assertTrue(result['errors'])
        self.assertEqual(result['actions'][-1]['Action'], 'Failed')

    def test_busy_appears_after_plan_not_removed(self):
        path = self.shader()
        states = iter([sg.ProcessState([]), sg.ProcessState([]), sg.ProcessState([{'pid': 900001, 'name': 'godot.exe'}])])
        self.guard.process_reader = lambda: next(states)
        result = self.guard.clean(True)
        self.assertTrue(path.exists())
        self.assertTrue(result['errors'])

    def test_protect_path_preserved(self):
        path = self.shader()
        result = self.guard.clean(True, [path.parent])
        self.assertTrue(path.exists())
        self.assertTrue(result['errors'])

    def test_hardlink_cache_skipped(self):
        path = self.shader()
        os.link(path, self.external / 'SDK/hardlink-guard.cache')
        self.assertGreater(path.stat().st_nlink, 1)
        self.assertEqual(self.guard.cache_plan()[0], [])
        self.guard.clean(True)
        self.assertTrue(path.exists())

    def test_junction_cache_root_skipped(self):
        link = self.root / 'godot/.godot/shader_cache'
        self.junction(link, self.external / 'SDK')
        self.assertEqual(self.guard.cache_plan()[0], [])

    def test_file_symlink_cache_skipped_or_permission_skip(self):
        target = self.external / 'SDK/guard.cache'
        target.write_bytes(b'untouched-target')
        link = self.root / 'godot/.godot/shader_cache/0123456789abcdef.cache'
        link.parent.mkdir(parents=True)
        try:
            os.symlink(target, link)
        except OSError as exc:
            self.skipTest('file symlink permission unavailable; no elevation: ' + str(exc))
        self.links.append(link)
        self.assertEqual(self.guard.cache_plan()[0], [])
        self.assertEqual(target.read_bytes(), b'untouched-target')

    def test_known_zig_hash_object_temp_layout_selected(self):
        files = [self.zig(name) for name in ('o/0123456789abcdef/code.o', 'h/0123456789abcdef/state.cache',
                                            'tmp/zig-0123456789abcdef/item.obj', '.tmp/0123456789abcdef/item.lib')]
        plan, _ = self.guard.cache_plan()
        self.assertEqual({Path(row['path']) for row in plan}, set(files))

    def test_nested_bytecode_source_directory_skipped(self):
        path = self.put('_godot_build/_tools/__pycache__/src/helper.pyc')
        self.assertFalse(any(Path(row['path']) == path for row in self.guard.cache_plan()[0]))

    def test_shader_hash_length_bounds_and_res_preserved(self):
        allowed = [self.shader('a' * length + '.cache') for length in (16, 64)]
        denied = [self.shader('b' * length + '.cache') for length in (15, 65)]
        denied.append(self.shader('a' * 16 + '.res'))
        self.assertEqual({Path(row['path']) for row in self.guard.cache_plan()[0]}, set(allowed))
        self.guard.clean(True)
        self.assertTrue(all(path.exists() for path in denied))

    def test_long_cache_path_skipped(self):
        # Creating long paths is supported by modern Python; never widen privileges.
        try:
            path = self.zig('/'.join(['a' * 48] * 4) + '/old.o')
        except OSError as exc:
            self.skipTest('long fixture paths unsupported: ' + str(exc))
        self.assertGreaterEqual(len(str(path)), 260)
        self.assertFalse(any(Path(row['path']) == path for row in self.guard.cache_plan()[0]), 'maintenance must skip 260+ paths')


class CompressionTests(Fixture):
    def sized_artifacts(self):
        root = self.artifact()
        paths = [root / name for name in ('cow_chase_horse_godot.exe', 'cow_chase_horse_godot.pck')]
        return root, paths

    def test_only_exact_identified_local_exe_pck(self):
        root, paths = self.sized_artifacts()
        self.put((root / 'other.exe').relative_to(self.root))
        self.put((root / 'settings.cfg').relative_to(self.root))
        self.put((root / 'source.c').relative_to(self.root))
        self.put('godot/cow_chase_horse_godot.exe')
        self.put('cow_chase_horse.exe')
        self.put('_godot_build/sdk/cow_chase_horse_godot.exe')
        with self.stat_patch({p: {'st_size': 2 * 1024**2} for p in paths}):
            plan, _ = self.guard.compression_plan(self.artifact_rows)
        self.assertEqual([Path(row['path']) for row in plan], paths)

    def test_compression_preview_readonly(self):
        root, paths = self.sized_artifacts()
        self.guard.policy['compression']['min_bytes'] = 1
        before = self.snapshot()
        report, code = self.guard.run('compact')
        self.assertEqual(code, 0)
        self.assertEqual(len(report['compression']['actions']), 2)
        self.assertTrue(all(x['Action'] == 'WouldCompress' for x in report['compression']['actions']))
        self.assertEqual(self.snapshot(), before)
        self.assertEqual(self.calls[0][0], False)

    def test_unrecognized_or_external_or_unc_roots_skipped(self):
        root, paths = self.sized_artifacts()
        self.guard.policy['compression']['min_bytes'] = 1
        rows = [{'Kind': 'Unknown', 'Path': str(root)}, {'Kind': 'Release', 'Path': str(self.external)},
                {'Kind': 'Release', 'Path': r'\\fake-server\share\godot\_package\release'}]
        self.assertEqual(self.guard.compression_plan(rows)[0], [])

    def test_non_ntfs_skipped(self):
        self.artifact()
        with patch.object(sg, 'filesystem', return_value='exFAT'):
            plan, notes = self.guard.compression_plan(self.artifact_rows)
        self.assertEqual(plan, [])
        self.assertTrue(notes)

    def test_busy_skips_compression(self):
        self.artifact()
        self.process = sg.ProcessState([{'pid': 900001, 'name': 'python.exe'}])
        self.assertEqual(self.guard.compression_plan(self.artifact_rows)[0], [])

    def test_process_error_skips_compression(self):
        self.artifact()
        self.process = sg.ProcessState([], 'mock enumeration error')
        self.assertEqual(self.guard.compression_plan(self.artifact_rows)[0], [])

    def test_unc_project_root_skipped_before_any_filesystem_access(self):
        original_root = self.guard.root
        try:
            self.guard.root = Path(r'\\fake-server\share\fake-project')
            with patch.object(sg, 'filesystem', side_effect=AssertionError('UNC volume must not be probed')):
                plan, notes = self.guard.compression_plan([])
            self.assertEqual(plan, [])
            self.assertTrue(notes)
        finally:
            self.guard.root = original_root

    def test_busy_appears_after_compression_plan_stops_runner(self):
        self.artifact()
        self.guard.policy['compression']['min_bytes'] = 1
        states = iter([sg.ProcessState([]), sg.ProcessState([{'pid': 900001, 'name': 'godot.exe'}])])
        self.guard.process_reader = lambda: next(states)
        runner = Mock(return_value=SimpleNamespace(returncode=0))
        result = self.guard.compact(True, runner=runner)
        runner.assert_not_called()
        self.assertTrue(result['errors'])
        self.assertEqual(len(result['actions']), 1)

    def test_mock_compression_tracks_stored_savings_not_logical_size(self):
        self.artifact()
        self.guard.policy['compression']['min_bytes'] = 1
        runner = Mock(return_value=SimpleNamespace(returncode=0))
        with patch.object(sg, 'stored_size', side_effect=[100, 60, 100, 50]):
            result = self.guard.compact(True, runner=runner)
        self.assertEqual([row['SavedBytes'] for row in result['actions']], [40, 50])
        self.assertFalse(result['errors'])

    def test_512mib_budget_virtual_metadata(self):
        _, paths = self.sized_artifacts()
        with self.stat_patch({p: {'st_size': 256 * 1024**2} for p in paths}):
            plan, _ = self.guard.compression_plan(self.artifact_rows)
        self.assertEqual(sum(row['bytes'] for row in plan), 512 * 1024**2)
        with self.stat_patch({p: {'st_size': 256 * 1024**2 + 1} for p in paths}):
            self.assertEqual(len(self.guard.compression_plan(self.artifact_rows)[0]), 1)

    def test_compression_minimum_size_boundary(self):
        _, paths = self.sized_artifacts()
        minimum = self.guard.policy['compression']['min_bytes']
        with self.stat_patch({paths[0]: {'st_size': minimum}, paths[1]: {'st_size': minimum - 1}}):
            self.assertEqual([Path(row['path']) for row in self.guard.compression_plan(self.artifact_rows)[0]], paths[:1])

    def test_hardlink_artifact_skipped(self):
        _, paths = self.sized_artifacts()
        os.link(paths[0], self.external / 'SDK/hardlink-guard.exe')
        self.guard.policy['compression']['min_bytes'] = 1
        self.assertEqual([Path(row['path']) for row in self.guard.compression_plan(self.artifact_rows)[0]], paths[1:])

    def test_reparse_artifact_root_skipped(self):
        root = self.root / 'godot/_package/linked_release'
        self.junction(root, self.external / 'SDK')
        self.assertEqual(self.guard.compression_plan([{'Kind': 'Release', 'Path': str(root)}])[0], [])

    def test_protected_artifact_root_skipped(self):
        root, paths = self.sized_artifacts()
        self.guard.policy['compression']['min_bytes'] = 1
        self.assertEqual(self.guard.compression_plan(self.artifact_rows, [paths[0]])[0], [])

    def test_long_artifact_paths_skipped(self):
        try:
            root = self.artifact('/'.join(['segment_' + 'y' * 40] * 4))
        except OSError as exc:
            self.skipTest('long fixture paths unsupported: ' + str(exc))
        self.guard.policy['compression']['min_bytes'] = 1
        self.assertGreaterEqual(len(str(root / 'cow_chase_horse_godot.exe')), 260)
        self.assertEqual(self.guard.compression_plan(self.artifact_rows)[0], [])

    def test_mock_runner_contentchange_stops_immediately(self):
        _, paths = self.sized_artifacts()
        self.guard.policy['compression']['min_bytes'] = 1
        calls = []
        def runner(command, **kwargs):
            calls.append(command)
            Path(command[-1]).write_bytes(b'mock malicious compression changed content')
            return SimpleNamespace(returncode=0)
        result = self.guard.compact(True, runner=runner)
        self.assertEqual(len(calls), 1)
        self.assertEqual(len(result['actions']), 1)
        self.assertEqual(result['actions'][0]['Action'], 'Failed')
        self.assertTrue(result['errors'])
        self.assertEqual(paths[1].read_bytes(), b'fake-build')

    def test_mock_runner_returncode_failure_no_delete(self):
        _, paths = self.sized_artifacts()
        self.guard.policy['compression']['min_bytes'] = 1
        before = [p.read_bytes() for p in paths]
        runner = Mock(return_value=SimpleNamespace(returncode=1))
        result = self.guard.compact(True, runner=runner)
        self.assertEqual(runner.call_count, 1)
        self.assertTrue(result['errors'])
        self.assertEqual([p.read_bytes() for p in paths], before)

    def test_mock_runner_success_hash_unchanged(self):
        _, paths = self.sized_artifacts()
        self.guard.policy['compression']['min_bytes'] = 1
        runner = Mock(return_value=SimpleNamespace(returncode=0))
        result = self.guard.compact(True, runner=runner)
        self.assertFalse(result['errors'])
        self.assertEqual(runner.call_count, 2)
        self.assertTrue(all(row['Action'] == 'Compressed' for row in result['actions']))

    def test_changed_identity_before_compression_runner_never_called(self):
        _, paths = self.sized_artifacts()
        self.guard.policy['compression']['min_bytes'] = 1
        original = self.guard.compression_plan
        def raced_plan(*args, **kwargs):
            result = original(*args, **kwargs)
            paths[0].write_bytes(b'changed before compact')
            return result
        runner = Mock(return_value=SimpleNamespace(returncode=0))
        with patch.object(self.guard, 'compression_plan', side_effect=raced_plan):
            result = self.guard.compact(True, runner=runner)
        runner.assert_not_called()
        self.assertTrue(result['errors'])


def add_attribute_cases():
    for name, mask in (('already_compressed', 0x800), ('reparse', 0x400), ('sparse', 0x200), ('encrypted', 0x4000), ('offline', 0x1000)):
        def test(self, mask=mask):
            _, paths = self.sized_artifacts()
            self.guard.policy['compression']['min_bytes'] = 1
            with self.stat_patch({p: {'st_file_attributes': mask} for p in paths}):
                self.assertEqual(self.guard.compression_plan(self.artifact_rows)[0], [])
        setattr(CompressionTests, 'test_' + name + '_attributes_skipped', test)


add_attribute_cases()


class ReportAndRunTests(Fixture):
    def test_native_windows_share_none_lock_excludes_second_open(self):
        if os.name != 'nt': self.skipTest('Windows native file lock required')
        path = self.root / '_maintenance/.space_guard.lock'
        with sg.FileLock(path):
            with self.assertRaises(sg.GuardError):
                with sg.FileLock(path): pass
        with sg.FileLock(path): pass

    def test_run_lock_contention_does_not_call_artifact_helper(self):
        path = self.root / '_maintenance/.space_guard.lock'
        with sg.FileLock(path):
            with self.assertRaises(sg.GuardError): self.guard.run('clean', apply=True)
        self.assertEqual(self.calls, [])

    def test_reports_rotate_only_owned_schema_prefix_keep5_latest(self):
        report_root = self.root / '_maintenance/space_guard_reports'
        report_root.mkdir()
        foreign = {'human.md': b'# human report', 'archive.zip': b'fake zip', 'config.json': b'{"setting":1}',
                   'spaceguard-20000101T000000Z-00000001.json': b'{bad',
                   'spaceguard-20000101T000000Z-00000002.json': b'{"managed_by":"foreign","report_schema":1}',
                   'spaceguard-20000101T000000Z-00000003.json': b'{"managed_by":"cow-chase-space-guard","report_schema":true}',
                   'not-owned-prefix.json': json.dumps(self.report()).encode()}
        for name, value in foreign.items(): (report_root / name).write_bytes(value)
        moments = [datetime(2026, 1, 1, 0, 0, index, tzinfo=timezone.utc) for index in range(8)]
        with patch.object(sg, 'datetime') as clock:
            clock.now.side_effect = moments
            for _ in moments: self.guard.write_report(self.report())
        owned = [p for p in report_root.iterdir() if sg.REPORT_PATTERN.fullmatch(p.name) and self.guard.owned_report(p)]
        self.assertEqual(len(owned), 5)
        self.assertTrue(self.guard.owned_report(report_root / 'latest.json'))
        for name, value in foreign.items(): self.assertEqual((report_root / name).read_bytes(), value)

    def test_foreign_latest_never_overwritten(self):
        root = self.root / '_maintenance/space_guard_reports'
        root.mkdir()
        latest = root / 'latest.json'
        latest.write_bytes(b'{"human_settings":"preserve"}')
        with self.assertRaises(sg.GuardError): self.guard.write_report(self.report())
        self.assertEqual(latest.read_bytes(), b'{"human_settings":"preserve"}')
        self.assertFalse(list(root.glob('.latest-*.tmp')))
        self.assertEqual({path.name for path in root.iterdir()}, {'latest.json'}, 'foreign latest refusal must not produce unbounded history')

    def test_badjson_latest_never_overwritten(self):
        root = self.root / '_maintenance/space_guard_reports'
        root.mkdir()
        latest = root / 'latest.json'
        latest.write_bytes(b'{bad-json')
        with self.assertRaises(sg.GuardError): self.guard.write_report(self.report())
        self.assertEqual(latest.read_bytes(), b'{bad-json')
        self.assertEqual({path.name for path in root.iterdir()}, {'latest.json'})

    def test_hardlink_latest_never_overwritten(self):
        root = self.root / '_maintenance/space_guard_reports'
        root.mkdir()
        latest = root / 'latest.json'
        latest.write_text(json.dumps(self.report()), encoding='utf-8')
        external = self.external / 'SDK/report-guard.json'
        os.link(latest, external)
        before = external.read_bytes()
        with self.assertRaises(sg.GuardError): self.guard.write_report(self.report())
        self.assertEqual(external.read_bytes(), before)
        self.assertEqual({path.name for path in root.iterdir()}, {'latest.json'})

    def test_same_second_new_report_path_exists_despite_token_sort(self):
        fixed = datetime(2026, 1, 1, tzinfo=timezone.utc)
        tokens = ['ffffffff', 'eeeeeeee', 'dddddddd', 'cccccccc', 'bbbbbbbb', '00000001']
        with patch.object(sg, 'datetime') as clock, patch.object(sg.uuid, 'uuid4', side_effect=[SimpleNamespace(hex=x + '0' * 24) for x in tokens]):
            clock.now.return_value = fixed
            for token in tokens:
                destination = Path(self.guard.write_report(self.report()))
                self.assertTrue(destination.is_file(), 'new report_path immediately rotated away: ' + token)
        root = self.root / '_maintenance/space_guard_reports'
        self.assertEqual(len([p for p in root.iterdir() if sg.REPORT_PATTERN.fullmatch(p.name)]), 5)

    def test_oversized_report_refused_without_huge_log(self):
        report = self.report()
        report['payload'] = 'x' * (256 * 1024)
        with self.assertRaises(sg.GuardError): self.guard.write_report(report)
        root = self.root / '_maintenance/space_guard_reports'
        self.assertFalse(list(root.glob('*.json')))

    def test_report_action_list_truncated_to100(self):
        report = self.report()
        report['cleanup'] = {'mode': 'preview', 'actions': [{'Action': 'Keep'}] * 400, 'notes': ['note'] * 30, 'errors': []}
        path = Path(self.guard.write_report(report))
        actual = json.loads(path.read_text(encoding='utf-8'))
        self.assertEqual(actual['cleanup']['action_count'], 400)
        self.assertEqual(len(actual['cleanup']['actions']), 100)
        self.assertEqual(len(actual['cleanup']['notes']), 20)

    def test_report_junction_root_refused(self):
        self.junction(self.root / '_maintenance/space_guard_reports', self.external / 'SDK')
        with self.assertRaises(sg.GuardError): self.guard.write_report(self.report())

    def test_prebuild_critical_code2_no_packager(self):
        self.disk.return_value = SimpleNamespace(free=5 * GIB)
        report, code = self.guard.run('auto', phase='pre-build', reserve_gib=1.5)
        self.assertEqual(code, 2)
        self.assertEqual(report['status'], 'blocked')
        self.assertTrue(Path(report['report_path']).is_file())

    def test_prebuild_partial_helper_failure_noncritical_nonblocking(self):
        self.artifact_rows = [{'Kind': 'Backup', 'Path': 'fixture-only', 'Action': 'Failed', 'Reason': 'mock locked file'}]
        report, code = self.guard.run('auto', phase='pre-build')
        self.assertEqual(code, 0)
        self.assertEqual(report['status'], 'warning')
        self.assertTrue(report['cleanup']['errors'])

    def test_postbuild_partial_failure_code3_does_not_rollback_or_save_delete(self):
        published = self.put('godot/_package/releases/new/cow_chase_horse_godot.pck', b'published-do-not-rollback')
        save = self.put('godot/save.dat', b'user-save-do-not-delete')
        self.artifact_rows = [{'Kind': 'Backup', 'Path': 'fixture-only', 'Action': 'Failed', 'Reason': 'mock locked file'}]
        report, code = self.guard.run('auto', phase='post-build')
        self.assertEqual(code, 3)
        self.assertEqual(published.read_bytes(), b'published-do-not-rollback')
        self.assertEqual(save.read_bytes(), b'user-save-do-not-delete')
        self.assertTrue(Path(report['report_path']).exists())

    def test_clean_helper_guarderror_no_fallback_deletion(self):
        path = self.put('godot/_package/unknown/personal.cfg', b'preserve')
        self.guard.artifact_runner = Mock(side_effect=sg.GuardError('mock helper blocked'))
        report, code = self.guard.run('clean', apply=True)
        self.assertEqual(code, 3)
        self.assertTrue(report['cleanup']['errors'])
        self.assertEqual(path.read_bytes(), b'preserve')


if __name__ == '__main__':
    unittest.main(verbosity=2)
