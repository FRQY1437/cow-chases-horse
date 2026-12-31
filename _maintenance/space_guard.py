"""Cow Chases Horse: conservative, bounded project-space maintenance (stdlib only).
Audit is read-only. clean/compact are previews unless --apply is explicit.
Only build_package's existing safety helper may remove build outputs; only exact
cache roots and owned report files are eligible for the Python cleaner.
"""
from __future__ import annotations

import argparse
import ctypes
from ctypes import wintypes
from dataclasses import dataclass
from datetime import datetime, timezone
import hashlib
import json
import math
import os
from pathlib import Path
import re
import shutil
import stat
import subprocess
import sys
import time
import uuid

GIB = 1024 ** 3
KERNEL = ctypes.WinDLL('kernel32', use_last_error=True) if os.name == 'nt' else None
OWNER = 'cow-chase-space-guard'
DEFAULT_ROOT = Path(__file__).absolute().parents[1]
POLICY_NAME = 'space_guard_policy.json'
REPORT_PATTERN = re.compile(r'^spaceguard-\d{8}T\d{6}Z-[0-9a-f]{8}\.json$')
TAG = re.compile(r'^b\d{8}_\d{6}_[1-9]\d*$')
CACHE_ROOTS = {
    'godot/.godot/shader_cache': 'shader',
    'godot/_verification/challenge_visual_userdata/Godot/app_userdata/奶牛追马 Cow Chases Horse/shader_cache': 'shader',
    'godot/_verification/cow_arrow_opengl_userdata/Godot/app_userdata/奶牛追马 Cow Chases Horse/shader_cache': 'shader',
    '_godot_build/_tools/__pycache__': 'bytecode',
    'godot/_verification/__pycache__': 'bytecode',
    '_godot_build/_native_tools/zig_cache': 'zig',
    '_godot_build/_native_tools/zig_temp': 'zig',
}
CURRENT_ENTRIES = {'cow_chase_horse.exe', 'godot/cow_chase_horse_godot.exe'}


class GuardError(RuntimeError):
    def __init__(self, message: str, code: int = 3):
        super().__init__(message)
        self.code = code


def integer(value, low, high, name):
    if type(value) is not int or not low <= value <= high:
        raise GuardError(f'策略 {name} 必须是 {low}..{high} 的整数（不接受布尔、字符串或小数）', 2)


def load_policy(path: Path):
    try:
        if not plain_file(path) or path.stat().st_size > 65536:
            raise GuardError('维护策略必须是最多64KiB的正常文件，不能是链接或硬链接', 2)
        raw = json.loads(path.read_text(encoding='utf-8-sig'))
    except (OSError, ValueError) as exc:
        raise GuardError(f'无法读取维护策略 {path.name}: {exc}', 2) from exc
    expected = {'schema_version', 'retention', 'thresholds', 'caches', 'reports', 'compression'}
    if type(raw) is not dict or set(raw) != expected or type(raw['schema_version']) is not int or raw['schema_version'] != 1:
        raise GuardError('维护策略 schema_version 必须为整数1，且字段必须与示例一致', 2)
    sections = {
        'retention': {'backups', 'releases', 'previous', 'stale_hours'},
        'thresholds': {'project_warn_gib', 'project_stop_gib', 'artifacts_warn_gib', 'artifacts_stop_gib', 'min_free_gib', 'warn_free_gib'},
        'caches': {'min_age_days', 'max_bytes_per_run'},
        'reports': {'keep'},
        'compression': {'min_bytes', 'max_bytes_per_run'},
    }
    for section, fields in sections.items():
        if type(raw[section]) is not dict or set(raw[section]) != fields:
            raise GuardError(f'策略 {section} 缺少字段或含未知字段', 2)
    for key in ('backups', 'releases', 'previous'):
        integer(raw['retention'][key], 1, 10, f'retention.{key}')
    integer(raw['retention']['stale_hours'], 24, 8760, 'retention.stale_hours')
    integer(raw['caches']['min_age_days'], 1, 365, 'caches.min_age_days')
    integer(raw['caches']['max_bytes_per_run'], 1048576, 4 * GIB, 'caches.max_bytes_per_run')
    integer(raw['reports']['keep'], 1, 20, 'reports.keep')
    integer(raw['compression']['min_bytes'], 4096, GIB, 'compression.min_bytes')
    integer(raw['compression']['max_bytes_per_run'], 1048576, 4 * GIB, 'compression.max_bytes_per_run')
    for key, value in raw['thresholds'].items():
        if type(value) not in (int, float) or not math.isfinite(value) or not 0 < value <= 1024:
            raise GuardError(f'策略 thresholds.{key} 必须是有限的正数（最多1024GiB）', 2)
    t = raw['thresholds']
    if not (t['project_warn_gib'] < t['project_stop_gib'] and t['artifacts_warn_gib'] < t['artifacts_stop_gib'] and t['min_free_gib'] <= t['warn_free_gib']):
        raise GuardError('策略预警值必须小于停止值，剩余空间预警值不得小于最低剩余空间', 2)
    return raw


def is_link(path: Path):
    info = path.lstat()
    return bool(getattr(info, 'st_file_attributes', 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT) or path.is_symlink()


def safe_ancestry(path: Path):
    for item in (path, *path.parents):
        if item.exists() or item.is_symlink():
            if is_link(item):
                return False
    return True


def plain_file(path: Path):
    return path.is_file() and safe_ancestry(path) and path.stat().st_nlink <= 1


def digest(path: Path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def stamp(info):
    return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, getattr(info, 'st_birthtime', info.st_ctime))


def stored_size(path: Path):
    if os.name != 'nt':
        return path.stat().st_size
    kernel = KERNEL
    fn = kernel.GetCompressedFileSizeW
    fn.argtypes = [wintypes.LPCWSTR, ctypes.POINTER(wintypes.DWORD)]
    fn.restype = wintypes.DWORD
    high = wintypes.DWORD()
    ctypes.set_last_error(0)
    low = fn(str(path), ctypes.byref(high))
    if low == 0xFFFFFFFF and ctypes.get_last_error():
        raise ctypes.WinError(ctypes.get_last_error())
    return (high.value << 32) | low


def filesystem(path: Path):
    if os.name != 'nt':
        return 'unsupported'
    kernel = KERNEL
    kernel.GetVolumePathNameW.argtypes = [wintypes.LPCWSTR, wintypes.LPWSTR, wintypes.DWORD]
    kernel.GetVolumePathNameW.restype = wintypes.BOOL
    kernel.GetVolumeInformationW.argtypes = [wintypes.LPCWSTR, wintypes.LPWSTR, wintypes.DWORD,
        ctypes.POINTER(wintypes.DWORD), ctypes.POINTER(wintypes.DWORD), ctypes.POINTER(wintypes.DWORD), wintypes.LPWSTR, wintypes.DWORD]
    kernel.GetVolumeInformationW.restype = wintypes.BOOL
    volume = ctypes.create_unicode_buffer(32768)
    if not kernel.GetVolumePathNameW(str(path), volume, len(volume)):
        raise ctypes.WinError(ctypes.get_last_error())
    name = ctypes.create_unicode_buffer(128)
    if not kernel.GetVolumeInformationW(volume.value, None, 0, None, None, None, name, len(name)):
        raise ctypes.WinError(ctypes.get_last_error())
    return name.value


@dataclass
class ProcessState:
    processes: list
    error: str = ''

    @property
    def busy(self):
        if self.error:
            return ['进程枚举失败，保守保护']
        pattern = re.compile(r'^(?:cow_chase_horse.*|godot.*|pythonw?|py|zig|clang.*|gcc|g\+\+|cl|link|lld.*|msbuild|scons)(?:\.exe)?$', re.I)
        ignored = {os.getpid()}
        by_pid = {p['pid']: p for p in self.processes}
        parent = by_pid.get(os.getpid(), {}).get('parent_pid')
        # Only the exact py.exe launcher ancestor of THIS invocation is exempt.
        # Other Python tools and unrelated launchers still protect shared caches.
        while parent in by_pid and parent not in ignored and by_pid[parent]['name'].lower() in {'py', 'py.exe'}:
            ignored.add(parent)
            parent = by_pid[parent].get('parent_pid')
        return [p['name'] for p in self.processes if p['pid'] not in ignored and pattern.match(p['name'])]

    @property
    def uncertain_binary(self):
        if self.error:
            return True
        return any(p['name'].lower().startswith('godot') or
                   (p['name'].lower().startswith('cow_chase_horse') and not p.get('path')) for p in self.processes)


def running_processes():
    if os.name != 'nt':
        return ProcessState([], 'Windows进程检查不可用')
    try:
        kernel = KERNEL
        class ENTRY(ctypes.Structure):
            _fields_ = [('dwSize', wintypes.DWORD), ('cntUsage', wintypes.DWORD), ('pid', wintypes.DWORD),
                        ('heap', ctypes.c_size_t), ('module', wintypes.DWORD), ('threads', wintypes.DWORD),
                        ('parent', wintypes.DWORD), ('priority', wintypes.LONG), ('flags', wintypes.DWORD),
                        ('name', wintypes.WCHAR * 260)]
        kernel.CreateToolhelp32Snapshot.restype = wintypes.HANDLE
        kernel.Process32FirstW.argtypes = [wintypes.HANDLE, ctypes.POINTER(ENTRY)]
        kernel.Process32NextW.argtypes = [wintypes.HANDLE, ctypes.POINTER(ENTRY)]
        kernel.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
        kernel.OpenProcess.restype = wintypes.HANDLE
        kernel.QueryFullProcessImageNameW.argtypes = [wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)]
        kernel.CloseHandle.argtypes = [wintypes.HANDLE]
        snapshot = kernel.CreateToolhelp32Snapshot(2, 0)
        if snapshot == ctypes.c_void_p(-1).value:
            raise ctypes.WinError(ctypes.get_last_error())
        result = []
        try:
            entry = ENTRY(); entry.dwSize = ctypes.sizeof(ENTRY)
            ok = kernel.Process32FirstW(snapshot, ctypes.byref(entry))
            if not ok:
                raise ctypes.WinError(ctypes.get_last_error())
            while ok:
                path = ''
                handle = kernel.OpenProcess(0x1000, False, entry.pid)
                if handle:
                    try:
                        text = ctypes.create_unicode_buffer(32768); length = wintypes.DWORD(len(text))
                        if kernel.QueryFullProcessImageNameW(handle, 0, text, ctypes.byref(length)):
                            path = text.value
                    finally:
                        kernel.CloseHandle(handle)
                result.append({'pid': entry.pid, 'parent_pid': entry.parent, 'name': entry.name, 'path': path})
                ctypes.set_last_error(0)
                ok = kernel.Process32NextW(snapshot, ctypes.byref(entry))
                if not ok and ctypes.get_last_error() != 18:  # ERROR_NO_MORE_FILES
                    raise ctypes.WinError(ctypes.get_last_error())
        finally:
            kernel.CloseHandle(snapshot)
        return ProcessState(result)
    except (OSError, ValueError) as exc:
        return ProcessState([], str(exc))


class FileLock:
    def __init__(self, path):
        self.path, self.handle = path, None

    def __enter__(self):
        if not safe_ancestry(self.path):
            raise GuardError('维护锁路径包含链接，拒绝操作')
        if os.name != 'nt':
            raise GuardError('实际维护需要Windows文件互斥锁')
        kernel = KERNEL
        kernel.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, ctypes.c_void_p, wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
        kernel.CreateFileW.restype = wintypes.HANDLE
        self.handle = kernel.CreateFileW(str(self.path), 0xC0000000, 0, None, 4, 0x80, None)
        if self.handle == ctypes.c_void_p(-1).value:
            raise GuardError('另一个维护程序正在运行，或维护锁无法打开；未清理任何文件')
        return self

    def __exit__(self, *args):
        kernel = KERNEL
        kernel.CloseHandle.argtypes = [wintypes.HANDLE]
        kernel.CloseHandle(self.handle)


def walk_files(root, errors, links):
    for folder, dirs, files in os.walk(root, followlinks=False, onerror=lambda exc: errors.append(str(exc))):
        kept = []
        for name in dirs:
            path = Path(folder) / name
            try:
                if is_link(path): links.append(str(path))
                else: kept.append(name)
            except OSError as exc:
                errors.append(str(exc))
        dirs[:] = kept
        for name in files:
            path = Path(folder) / name
            try:
                if is_link(path): links.append(str(path))
                else: yield path
            except OSError as exc:
                errors.append(str(exc))


def scan_tree(root):
    logical = stored = count = artifacts = 0
    groups, errors, links = {}, [], []
    if not root.exists():
        return {'logical_bytes': 0, 'stored_bytes': 0, 'files': 0, 'artifact_bytes': 0, 'top': [], 'errors': [], 'skipped_links': 0}
    if not safe_ancestry(root):
        raise GuardError('扫描根路径包含链接，拒绝跟随')
    for path in walk_files(root, errors, links):
        try:
            size = path.stat().st_size; actual = stored_size(path)
            relative = path.relative_to(root)
            key = relative.parts[0]
            logical += size; stored += actual; count += 1
            group = groups.setdefault(key, {'name': key, 'logical_bytes': 0, 'stored_bytes': 0})
            group['logical_bytes'] += size; group['stored_bytes'] += actual
            if relative.parts[:2] == ('godot', '_package'):
                artifacts += size
        except OSError as exc:
            errors.append(str(exc))
    return {'logical_bytes': logical, 'stored_bytes': stored, 'files': count, 'artifact_bytes': artifacts,
            'top': sorted(groups.values(), key=lambda row: row['logical_bytes'], reverse=True)[:15],
            'errors': errors[:20], 'skipped_links': len(links)}


def valid_release_marker(path):
    marker = path / '.build-artifact.json'
    if not plain_file(marker) or marker.stat().st_size > 16384:
        return False
    try:
        data = json.loads(marker.read_text(encoding='utf-8-sig'))
        if type(data) is not dict:
            return False
        if type(data.get('schemaVersion')) is not int or data['schemaVersion'] != 1 or data.get('managedBy') != 'cow_chase_horse.build_package' or data.get('kind') != 'release' or type(data.get('tag')) is not str or not TAG.fullmatch(data['tag']) or type(data.get('publishedUtc')) is not str:
            return False
        datetime.strptime(data['tag'][1:].rsplit('_', 1)[0], '%Y%m%d_%H%M%S')
        when = datetime.fromisoformat(data['publishedUtc'].replace('Z', '+00:00'))
        return when.utcoffset() is not None and when.utcoffset().total_seconds() == 0
    except (ValueError, TypeError, KeyError, OSError):
        return False


def ps_quote(value):
    return "'" + str(value).replace("'", "''") + "'"


def run_artifact_helper(root, policy, apply, protect_paths):
    helper = root / 'godot/_verification/build_artifact_retention.ps1'
    if not plain_file(helper):
        raise GuardError('缺少正常的打包保留助手，拒绝猜测或扩大垃圾范围')
    retention = policy['retention']
    args = f" -PackageRoot {ps_quote(root / 'godot/_package')} -KeepBackups {retention['backups']} -KeepReleases {retention['releases']} -KeepPrevious {retention['previous']} -StaleHours {retention['stale_hours']} -Json"
    if apply: args += ' -Apply'
    if protect_paths: args += ' -ProtectPath @(' + ','.join(ps_quote(path) for path in protect_paths) + ')'
    command = "[Console]::OutputEncoding = New-Object System.Text.UTF8Encoding($false); $ErrorActionPreference='Stop'; try { & " + ps_quote(helper) + args + " } catch { [Console]::Error.WriteLine($_.Exception.Message); exit 3 }"
    try:
        # Normal Windows terminal needs no filesystem scratch or persistent log.
        # A denied child/pipe is an error: never retry around a sandbox denial.
        result = subprocess.run(['powershell.exe', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', command],
                                cwd=root, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=90, check=False)
    except (OSError, subprocess.TimeoutExpired) as exc:
        raise GuardError(f'无法安全获取保留计划；未尝试替代删除方式: {exc}') from exc
    if result.returncode:
        raise GuardError('保留助手未完成: ' + result.stderr.decode('utf-8', errors='replace')[-3000:])
    try:
        rows = json.loads(result.stdout.decode('utf-8-sig'))
    except (ValueError, UnicodeError) as exc:
        raise GuardError('保留助手未返回有效JSON；不执行替代清理') from exc
    if type(rows) is dict: rows = [rows]
    if type(rows) is not list or any(type(row) is not dict or not {'Kind', 'Path', 'Action', 'Reason'} <= set(row) for row in rows):
        raise GuardError('保留助手JSON结构不符合协议')
    return rows


class SpaceGuard:
    def __init__(self, root=DEFAULT_ROOT, policy_path=None, *, process_reader=running_processes,
                 artifact_runner=run_artifact_helper, now=time.time):
        self.root = Path(os.path.abspath(root))
        if not safe_ancestry(self.root) or not plain_file(self.root / 'godot/project.godot'):
            raise GuardError('需要真实的奶牛追马工程路径，不能是链接或缺少 project.godot')
        self.maintenance = self.root / '_maintenance'
        if not self.maintenance.is_dir() or not safe_ancestry(self.maintenance):
            raise GuardError('维护目录缺失或包含链接')
        self.policy = load_policy(Path(policy_path) if policy_path else self.maintenance / POLICY_NAME)
        self.process_reader, self.artifact_runner, self.now = process_reader, artifact_runner, now

    def audit(self, reserve_gib=0, output_dir=None):
        if not math.isfinite(reserve_gib) or not 0 <= reserve_gib <= 20:
            raise GuardError('预留空间必须是0..20GiB的有限数', 2)
        data = scan_tree(self.root)
        warnings, critical, disks = [], [], []
        t = self.policy['thresholds']; reserve = reserve_gib * GIB
        if data['errors']: critical.append('项目部分文件无法计量，不能安全判断空间预算')
        for label, size, warn, stop in [
            ('项目逻辑文件大小', data['logical_bytes'], t['project_warn_gib'], t['project_stop_gib']),
            ('本地构建产物', data['artifact_bytes'], t['artifacts_warn_gib'], t['artifacts_stop_gib']),
        ]:
            if size + reserve >= stop * GIB: critical.append(f'{label} 加预留空间达到停止阈值 {stop:g}GiB')
            elif size >= warn * GIB: warnings.append(f'{label} 达到预警值 {warn:g}GiB')
        check_paths = [self.root]
        external = None
        if output_dir:
            output = Path(os.path.abspath(output_dir))
            if not output.is_relative_to(self.root):
                check_paths.append(output)
                owned = [output] if output.exists() else []
                if output.parent.exists() and safe_ancestry(output.parent):
                    pattern = re.compile(re.escape(output.name) + r'\.previous\.(b\d{8}_\d{6}_[1-9]\d*)$')
                    for sibling in output.parent.iterdir():
                        if sibling.is_dir() and pattern.fullmatch(sibling.name) and safe_ancestry(sibling) and valid_release_marker(sibling):
                            owned.append(sibling)
                total = 0
                for path in owned:
                    try:
                        part = scan_tree(path)
                        total += part['logical_bytes']
                        if part['errors']: critical.append('外部发布目录部分文件无法计量')
                    except GuardError as exc:
                        critical.append(str(exc))
                external = {'path': str(output), 'logical_bytes': total, 'managed_folders': len(owned), 'mode': 'audit_only'}
                if total + reserve >= t['artifacts_stop_gib'] * GIB: critical.append('桌面/外部受管发布历史达到停止阈值；仅预警，不自动删除个人目录')
                elif total >= t['artifacts_warn_gib'] * GIB: warnings.append('桌面/外部受管发布历史达到预警值；建议使用 build.cmd -Local')
        checked = set()
        for path in check_paths:
            probe = path
            while not probe.exists() and probe != probe.parent: probe = probe.parent
            try:
                key = str(probe.anchor).lower()
                if key in checked: continue
                checked.add(key)
                free = shutil.disk_usage(probe).free
                disks.append({'path': str(probe), 'free_bytes': free})
                if free < (t['min_free_gib'] + reserve_gib) * GIB: critical.append(f'{probe.anchor} 剩余空间低于最低 {t["min_free_gib"]:g}GiB + 预留 {reserve_gib:g}GiB')
                elif free < t['warn_free_gib'] * GIB: warnings.append(f'{probe.anchor} 剩余空间低于 {t["warn_free_gib"]:g}GiB')
            except OSError as exc:
                critical.append(f'无法读取磁盘剩余空间: {exc}')
        state = self.process_reader()
        return {'managed_by': OWNER, 'report_schema': 1, 'created_utc': datetime.now(timezone.utc).isoformat(),
                'status': 'blocked' if critical else ('warning' if warnings else 'ok'), 'project': data,
                'external_output': external, 'disks': disks, 'warnings': warnings, 'critical': critical,
                'protected_processes': state.busy, 'binary_protection': state.uncertain_binary,
                'policy': self.policy, 'reserve_gib': reserve_gib}

    def cache_plan(self):
        state = self.process_reader()
        result, errors = [], []
        if state.busy:
            return [], ['共享缓存保护：' + ', '.join(sorted(set(state.busy)))]
        cutoff = self.now() - self.policy['caches']['min_age_days'] * 86400
        for relative, kind in CACHE_ROOTS.items():
            root = self.root / relative
            if not root.exists(): continue
            if not safe_ancestry(root):
                errors.append(f'跳过链接缓存: {relative}'); continue
            links = []
            for path in walk_files(root, errors, links):
                name = path.name.lower()
                allowed = ((kind == 'shader' and re.fullmatch(r'[0-9a-f]{16,64}\.cache', name)) or
                           (kind == 'bytecode' and path.suffix.lower() == '.pyc') or
                           (kind == 'zig' and path.suffix.lower() in {'.o', '.obj', '.a', '.lib', '.cache', '.pdb'}))
                parents = path.relative_to(root).parts[:-1]
                if kind == 'zig':
                    allowed = allowed and all(part in {'o', 'h', 'tmp', '.tmp'} or
                        re.fullmatch(r'(?:zig-)?[0-9a-fA-F]{16,64}', part) for part in parents)
                elif kind == 'bytecode':
                    allowed = allowed and not parents  # Never wander into nested source folders.
                try:
                    info = path.stat()
                    newest = max(info.st_mtime, getattr(info, 'st_birthtime', info.st_ctime))
                    if allowed and len(str(path)) < 260 and plain_file(path) and newest < cutoff:
                        result.append({'path': str(path), 'relative': path.relative_to(self.root).as_posix(),
                                       'bytes': info.st_size, 'identity': stamp(info), 'kind': kind})
                except OSError as exc:
                    errors.append(str(exc))
        selected, used = [], 0
        for row in sorted(result, key=lambda item: (item['identity'][3], item['relative'])):
            if used + row['bytes'] <= self.policy['caches']['max_bytes_per_run']:
                selected.append(row); used += row['bytes']
        return selected, errors

    def clean(self, apply=False, protect_paths=()):
        actions, errors = [], []
        state = self.process_reader()
        helper_apply = apply and not state.busy and not state.uncertain_binary
        try:
            rows = self.artifact_runner(self.root, self.policy, helper_apply, list(protect_paths))
            actions += rows
            errors += [f'{row["Path"]}: {row["Reason"]}' for row in rows if row['Action'] == 'Failed']
        except GuardError as exc:
            errors.append(str(exc))
        if apply and not helper_apply:
            actions.append({'Kind': 'Protection', 'Path': str(self.root / 'godot/_package'), 'Action': 'Skipped', 'Reason': '游戏或开发工具正在运行（或进程状态不明），未删除任何构建文件'})
        cache, notes = self.cache_plan()
        for row in cache:
            path = Path(row['path'])
            action = 'WouldRemove'
            if apply:
                try:
                    if self.process_reader().busy: raise GuardError('有工具/游戏启动，停止缓存清理')
                    if len(str(path)) >= 260 or not plain_file(path) or stamp(path.stat()) != row['identity']: raise GuardError('缓存文件或路径自计划后改变')
                    if any(Path(os.path.abspath(p)) == path or path.is_relative_to(Path(os.path.abspath(p))) for p in protect_paths):
                        raise GuardError('缓存文件在保护列表中')
                    path.unlink()
                    action = 'Removed'
                except (OSError, GuardError) as exc:
                    errors.append(f'{row["relative"]}: {exc}'); action = 'Failed'
            actions.append({'Kind': 'Cache', 'Path': row['relative'], 'Action': action, 'Reason': row['kind'], 'Bytes': row['bytes']})
        return {'mode': 'apply' if apply else 'preview', 'actions': actions, 'errors': errors, 'notes': notes}

    def compression_plan(self, artifact_rows, protect_paths=()):
        state = self.process_reader()
        if state.busy: return [], ['有游戏/开发工具运行，保守跳过自动压缩']
        if str(self.root).startswith('\\\\'): return [], ['网络共享不自动压缩']
        if filesystem(self.root).upper() != 'NTFS': return [], ['此文件系统不支持NTFS透明压缩，未尝试替代算法']
        result, used = [], 0
        protected = [Path(os.path.abspath(p)) for p in protect_paths]
        roots = [Path(row['Path']) for row in artifact_rows if row.get('Kind') in {'Backup', 'Release', 'Previous'}]
        for root in sorted(set(roots)):
            if not root.is_relative_to(self.root / 'godot/_package') or not safe_ancestry(root): continue
            if any(root == p or root.is_relative_to(p) or p.is_relative_to(root) for p in protected): continue
            for name in ('cow_chase_horse_godot.exe', 'cow_chase_horse_godot.pck'):
                path = root / name
                if not plain_file(path): continue
                info = path.stat(); attrs = getattr(info, 'st_file_attributes', 0)
                if len(str(path)) >= 260 or attrs & (0x800 | 0x1000 | 0x200 | 0x4000): continue
                if info.st_size < self.policy['compression']['min_bytes'] or used + info.st_size > self.policy['compression']['max_bytes_per_run']: continue
                if path.relative_to(self.root).as_posix() in CURRENT_ENTRIES: continue
                result.append({'path': str(path), 'bytes': info.st_size, 'identity': stamp(info)})
                used += info.st_size
        return result, []

    def compact(self, apply=False, protect_paths=(), runner=None):
        try:
            rows = self.artifact_runner(self.root, self.policy, False, list(protect_paths))
            plan, notes = self.compression_plan(rows, protect_paths)
        except (OSError, GuardError) as exc:
            return {'mode': 'apply' if apply else 'preview', 'actions': [], 'notes': [], 'errors': [str(exc)]}
        actions, errors = [], []
        for row in plan:
            path = Path(row['path']); action, saved = 'WouldCompress', 0
            if apply:
                try:
                    if self.process_reader().busy or not plain_file(path) or stamp(path.stat()) != row['identity']:
                        raise GuardError('进程、路径或文件自计划后改变，停止压缩')
                    before = digest(path); original = stored_size(path)
                    result = (runner or subprocess.run)(['compact.exe', '/C', '/A', '/Q', str(path)],
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=120, check=False)
                    if digest(path) != before: raise GuardError('压缩后内容校验失败；停止后续处理')
                    if result.returncode: raise GuardError('NTFS压缩失败，保留文件原状并跳过')
                    saved = original - stored_size(path); action = 'Compressed'
                except (OSError, GuardError, subprocess.TimeoutExpired) as exc:
                    errors.append(f'{path.name}: {exc}'); action = 'Failed'
            actions.append({'Kind': 'Compression', 'Path': str(path), 'Action': action, 'Bytes': row['bytes'], 'SavedBytes': saved})
            if errors: break
        return {'mode': 'apply' if apply else 'preview', 'actions': actions, 'notes': notes, 'errors': errors}

    def write_report(self, report):
        root = self.maintenance / 'space_guard_reports'
        if not safe_ancestry(root): raise GuardError('报告目录包含链接，拒绝写入')
        root.mkdir(exist_ok=True)
        latest = root / 'latest.json'
        if (latest.exists() or latest.is_symlink()) and not self.owned_report(latest):
            raise GuardError('latest.json不是维护程序的正常报告，拒绝覆盖或产生新的历史报告')
        # Reports carry ownership, unlike legacy human reports/archives.
        content = dict(report)
        for key in ('cleanup', 'compression'):
            if key in content:
                value = dict(content[key]); value['action_count'] = len(value['actions']); value['actions'] = value['actions'][:100]
                value['errors'] = value.get('errors', [])[:20]; value['notes'] = value.get('notes', [])[:20]
                content[key] = value
        encoded = json.dumps(content, ensure_ascii=False, indent=2).encode('utf-8')
        if len(encoded) > 256 * 1024: raise GuardError('报告超出256KiB上限，拒绝产生巨大日志')
        token = uuid.uuid4().hex[:8]
        name = 'spaceguard-' + datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ') + '-' + token + '.json'
        destination = root / name
        with destination.open('xb') as stream: stream.write(encoded)
        latest = root / 'latest.json'
        if (latest.exists() or latest.is_symlink()) and not self.owned_report(latest): raise GuardError('latest.json不是维护程序的正常报告，拒绝覆盖')
        temporary = root / ('.latest-' + token + '.tmp')
        try:
            with temporary.open('xb') as stream: stream.write(encoded)
            if not safe_ancestry(root): raise GuardError('报告祖先路径发生变化')
            os.replace(temporary, latest)
        finally:
            if temporary.exists() and plain_file(temporary): temporary.unlink()
        owned = [path for path in root.iterdir() if REPORT_PATTERN.fullmatch(path.name) and self.owned_report(path)]
        others = sorted((path for path in owned if path != destination),
                        key=lambda path: (path.stat().st_mtime_ns, path.name), reverse=True)
        # Always retain the just-created report even if timestamps share a tick.
        for path in others[self.policy['reports']['keep'] - 1:]:
            if plain_file(path) and self.owned_report(path): path.unlink()
        return str(destination)

    @staticmethod
    def owned_report(path):
        if not plain_file(path) or path.stat().st_size > 256 * 1024: return False
        try:
            data = json.loads(path.read_text(encoding='utf-8-sig'))
            return type(data) is dict and data.get('managed_by') == OWNER and type(data.get('report_schema')) is int and data['report_schema'] == 1
        except (OSError, ValueError):
            return False

    def run(self, mode, *, apply=False, phase=None, reserve_gib=0, output_dir=None, protect_paths=(), save_report=False):
        mutate = apply or mode == 'auto' or save_report
        lock = FileLock(self.maintenance / '.space_guard.lock') if mutate else None
        if lock: lock.__enter__()
        try:
            before = self.audit(reserve_gib, output_dir)
            cleanup = compression = None
            if mode in {'clean', 'auto'}:
                cleanup = self.clean(apply or mode == 'auto', protect_paths)
            if mode == 'compact' or (mode == 'auto' and phase == 'post-build'):
                compression = self.compact(apply or mode == 'auto', protect_paths)
            after = self.audit(reserve_gib, output_dir) if mutate else before
            after['mode'] = mode; after['phase'] = phase
            if cleanup: after['cleanup'] = cleanup
            if compression: after['compression'] = compression
            problems = sum(len(value['errors']) for value in (cleanup, compression) if value)
            if problems:
                after['warnings'].append('部分维护未完成；文件已保留，请查看维护结果')
                if after['status'] == 'ok': after['status'] = 'warning'
            if mutate: after['report_path'] = self.write_report(after)
            code = 2 if after['critical'] else (3 if problems and (mode != 'auto' or phase == 'post-build') else 0)
            return after, code
        finally:
            if lock: lock.__exit__(None, None, None)


def print_report(report, as_json=False):
    if as_json:
        print(json.dumps(report, ensure_ascii=False, indent=2)); return
    project = report['project']
    print('\n奶牛追马 · 项目空间管家')
    print(f'文件大小 {project["logical_bytes"] / GIB:.2f} GiB | 数据占用 {project["stored_bytes"] / GIB:.2f} GiB | 构建产物 {project["artifact_bytes"] / GIB:.2f} GiB')
    print('状态：' + {'ok': '正常', 'warning': '注意', 'blocked': '停止新增构建，避免继续堆积'}[report['status']])
    for disk in report['disks']: print(f'磁盘 {disk["path"]}: 可用 {disk["free_bytes"] / GIB:.2f} GiB')
    for item in report['critical'] + report['warnings']: print('提示：' + item)
    if report['protected_processes']: print('运行保护：' + ', '.join(sorted(set(report['protected_processes']))))
    for key, label in [('cleanup', '清理'), ('compression', '压缩')]:
        if key in report:
            data = report[key]; counts = {}
            for row in data['actions']: counts[row['Action']] = counts.get(row['Action'], 0) + 1
            print(f'{label}（{data["mode"]}）：' + (', '.join(f'{action}={count}' for action, count in sorted(counts.items())) or '无安全可处理项'))
            for row in [item for item in data['actions'] if item['Action'] in {'WouldRemove', 'WouldTrim', 'WouldCompress', 'Failed'}][:20]:
                print(f'  {row["Action"]}: {row["Path"]}')
            for note in data['notes'][:5]: print('保护：' + note)
            for error in data['errors'][:5]: print('未完成：' + error)
    print('主要占用：')
    for row in project['top'][:6]: print(f'  {row["name"]}: 文件 {row["logical_bytes"] / GIB:.2f} GiB / 数据 {row["stored_bytes"] / GIB:.2f} GiB')
    if report.get('report_path'): print('维护报告：' + report['report_path'])
    print('只处理明确可再生成产物；源码、素材、存档、未知文件及项目外个人文件不会被自动删除。')


def menu(guard):
    while True:
        report, _ = guard.run('audit'); print_report(report)
        print('\n1 仅检查  2 预览清理  3 安全清理  4 预览压缩  5 安全压缩  0 退出')
        try: choice = input('选择 [0]：').strip()
        except EOFError: return 0
        if choice in ('', '0'): return 0
        if choice not in {'1', '2', '3', '4', '5'}: continue
        mode = 'audit' if choice == '1' else ('clean' if choice in {'2', '3'} else 'compact')
        apply = choice in {'3', '5'}
        if apply and input('仅按白名单处理并保留运行中文件。输入 YES 确认：').strip() != 'YES': continue
        report, code = guard.run(mode, apply=apply); print_report(report)
        input('按回车返回菜单…')


def main(argv=None):
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, 'reconfigure'): stream.reconfigure(encoding='utf-8', errors='replace')
    parser = argparse.ArgumentParser(description='项目空间维护；默认只检查，明确 --apply 才删除或压缩。')
    parser.add_argument('--root', type=Path, default=DEFAULT_ROOT)
    parser.add_argument('--policy', type=Path)
    sub = parser.add_subparsers(dest='mode')
    for name in ('audit', 'clean', 'compact', 'auto'):
        command = sub.add_parser(name)
        command.add_argument('--json', action='store_true')
        command.add_argument('--output-dir', type=Path)
        command.add_argument('--reserve-gib', type=float, default=0)
        command.add_argument('--protect-path', type=Path, action='append', default=[])
        if name == 'auto': command.add_argument('--phase', choices=['pre-build', 'post-build'], required=True)
        else:
            command.add_argument('--report', action='store_true', help='明确写入受管且数量有限的JSON报告')
            if name != 'audit': command.add_argument('--apply', action='store_true')
    args = parser.parse_args(argv)
    try:
        guard = SpaceGuard(args.root, args.policy)
        if not args.mode:
            if sys.stdin.isatty(): return menu(guard)
            report, code = guard.run('audit'); print_report(report); return code
        report, code = guard.run(args.mode, apply=getattr(args, 'apply', False), phase=getattr(args, 'phase', None),
                                reserve_gib=args.reserve_gib, output_dir=args.output_dir, protect_paths=args.protect_path,
                                save_report=getattr(args, 'report', False))
        print_report(report, args.json)
        return code
    except (GuardError, OSError) as exc:
        print('空间管家未执行危险替代操作：' + str(exc), file=sys.stderr)
        return exc.code if isinstance(exc, GuardError) else 3


if __name__ == '__main__':
    raise SystemExit(main())
