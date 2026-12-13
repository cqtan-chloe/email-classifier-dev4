# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Evidence for threat-model T1-T3 (supportive/docs/spec/threat_model.md): while a Guard is
#       active, network calls are blocked and recorded, data-file reads and all file
#       writes are recorded, and input mail files are hashed before and after.
# GOTCHA: Python audit hooks cannot be removed once added, so one hook is installed
#         for the process and does nothing unless a Guard is active.
# GOTCHA: Raising inside an audit hook aborts the audited operation; that is how
#         network calls are blocked. Only socket events are blocked, never file I/O.
# GOTCHA: mailbox.mbox opens the file with mode 'rb+' even when only reading, so
#         '+' opens without w/a/x are listed as opened_read_write, not written;
#         the before/after hashes are the proof the mail did not change.
# GOTCHA: os.open (used by filelock) audits with mode None and numeric flags, so
#         the mode is worked out from the flags; otherwise creating a file looks like a read.
# NOTE: Inputs can be added after the guard starts (add_inputs), so the run can
#       read its input list while guarded; each is hashed when it is added.
# WARNING: Only Python-level activity is seen. A native library opening its own
#          connection would bypass this (see "Known limits" in the threat model).
# ===========================================
"""Run guard: blocks network access and records file access for a run."""

from __future__ import annotations

import hashlib
import json
import os
import site
import sys
import sysconfig
from pathlib import Path
from typing import TYPE_CHECKING, Any, Self

if TYPE_CHECKING:
	from collections.abc import Iterable
	from types import TracebackType

# Audit events that reach the network (connect, name lookup, send).
NETWORK_EVENTS = frozenset(
	{
		"socket.connect",
		"socket.getaddrinfo",
		"socket.gethostbyname",
		"socket.gethostbyaddr",
		"socket.sendto",
		"socket.sendmsg",
	}
)
# Reads of code and library files are not data access; leave them out of the record.
CODE_SUFFIXES = (".py", ".pyc", ".pyd", ".dll", ".so", ".pth", ".typed", ".json.gz")
# Package metadata (entry points, licences) read at import time is not data access.
METADATA_DIRS = (".dist-info", ".egg-info")
# Audit events that delete or rename files (shutil.rmtree also fires os.rmdir per folder).
DELETE_EVENTS = frozenset({"os.remove", "os.rmdir", "shutil.rmtree"})
RENAME_EVENT = "os.rename"  # os.replace audits as os.rename too
HASH_CHUNK = 1 << 20

_active: Guard | None = None
_hook_installed = False


class NetworkBlockedError(PermissionError):
	"""Raised when code inside a Guard tries to use the network."""


def _library_roots() -> tuple[str, ...]:
	paths = sysconfig.get_paths()
	roots = {sys.prefix, sys.base_prefix, paths.get("purelib", ""), paths.get("platlib", ""), paths.get("stdlib", "")}
	roots.update(site.getsitepackages())
	if site.ENABLE_USER_SITE:
		roots.add(site.getusersitepackages())
	return tuple(str(Path(r).resolve()).lower() for r in roots if r)


def _hook(event: str, args: tuple[Any, ...]) -> None:
	g = _active
	if g is None:
		return
	if event in NETWORK_EVENTS:
		g.network_attempts.append({"event": event, "target": repr(args[1] if event == "socket.connect" else args[0])[:200]})
		msg = f"network access blocked by guard: {event}"
		raise NetworkBlockedError(msg)
	if event in DELETE_EVENTS and args:
		g.files_deleted.add(str(args[0]))
		return
	if event == RENAME_EVENT and len(args) > 1:
		g.files_renamed.append({"from": str(args[0]), "to": str(args[1])})
		return
	if event == "open":
		path, mode, flags = (*args, None, None, None)[:3]
		if isinstance(path, str):
			if not isinstance(mode, str):
				mode = _mode_from_flags(flags if isinstance(flags, int) else 0)
			g.note_open(path, mode)


def _mode_from_flags(flags: int) -> str:
	"""Mode text for an os.open call, in the terms note_open uses."""
	if flags & (os.O_WRONLY | os.O_CREAT | os.O_TRUNC | os.O_APPEND):
		return "w"
	return "r+" if flags & os.O_RDWR else "r"


def _install_hook() -> None:
	global _hook_installed  # noqa: PLW0603 - one process-wide hook, see GOTCHA above
	if not _hook_installed:
		sys.addaudithook(_hook)
		_hook_installed = True


def active() -> Guard | None:
	"""The guard of the current run, if any (lets a run check its own record)."""
	return _active


def sha256(path: Path) -> str:
	h = hashlib.sha256()
	with path.open("rb") as f:
		while chunk := f.read(HASH_CHUNK):
			h.update(chunk)
	return h.hexdigest()


class Guard:
	"""Context manager: `with Guard(inputs) as g: ...` then `g.manifest()`."""

	def __init__(self, inputs: Iterable[Path] = ()) -> None:
		self.inputs = [Path(p).resolve() for p in inputs]
		self.hash_before: dict[str, str] = {}
		self.hash_after: dict[str, str] = {}
		self.files_read: set[str] = set()
		self.files_written: set[str] = set()
		self.files_opened_rw: set[str] = set()
		self.files_deleted: set[str] = set()
		self.files_renamed: list[dict[str, str]] = []
		self.network_attempts: list[dict[str, str]] = []
		self._skip = _library_roots()

	def note_open(self, path: str, mode: str) -> None:
		full = str(Path(path).resolve())
		low = full.lower()
		if any(c in mode for c in "wax"):
			self.files_written.add(full)
		elif "+" in mode:
			self.files_opened_rw.add(full)
		elif not (low.endswith(CODE_SUFFIXES) or low.startswith(self._skip) or any(d in low for d in METADATA_DIRS)):
			self.files_read.add(full)

	def __enter__(self) -> Self:
		global _active  # noqa: PLW0603 - the hook reads the active guard
		if _active is not None:
			msg = "a Guard is already active"
			raise RuntimeError(msg)
		self.hash_before = {str(p): sha256(p) for p in self.inputs}
		_install_hook()
		_active = self
		return self

	def add_inputs(self, paths: Iterable[Path]) -> None:
		"""Hash further input files now; they are hashed again when the guard ends."""
		for p in paths:
			full = Path(p).resolve()
			if str(full) not in self.hash_before:
				self.inputs.append(full)
				self.hash_before[str(full)] = sha256(full)

	def __exit__(self, exc_type: type[BaseException] | None, exc: BaseException | None, tb: TracebackType | None) -> None:
		global _active  # noqa: PLW0603
		_active = None
		self.hash_after = {str(p): sha256(p) for p in self.inputs}

	def manifest(self) -> dict[str, Any]:
		return {
			"inputs": [
				{"file": f, "sha256_before": self.hash_before.get(f), "sha256_after": self.hash_after.get(f)}
				for f in sorted(self.hash_before)
			],
			"mail_unchanged": self.hash_before == self.hash_after,
			"files_read": sorted(self.files_read),
			"files_written": sorted(self.files_written),
			"files_opened_read_write": sorted(self.files_opened_rw),
			"files_deleted": sorted(self.files_deleted),
			"files_renamed": self.files_renamed,
			"network_attempts": self.network_attempts,
		}

	def write_manifest(self, path: Path) -> None:
		path.parent.mkdir(parents=True, exist_ok=True)
		path.write_text(json.dumps(self.manifest(), indent=2), encoding="utf-8")
