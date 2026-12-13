# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# WARNING: Read-only. mbox files are opened with create=False; nothing here may modify them.
# WARNING: Email content is kept in memory only. Do not cache Email objects to disk.
# GOTCHA: Takeout mbox stores labels in X-Gmail-Labels as a CSV line; labels that
#         contain commas are quoted, so it must be parsed with csv, not split(',').
# GOTCHA: Long headers are folded (CRLF + whitespace). Unfold before decoding, or a
#         folded X-Gmail-Labels line splits a label and the csv parser drops the rest.
# NOTE: Input is explicit: one .mbox file, or a .txt list of .mbox paths (one per
#       line). The account name is the file name without .mbox, so two inputs with
#       the same file name are refused (their emails would merge into one account).
# GOTCHA: List files saved by Notepad may start with a BOM, and "Copy as path" in
#         Explorer wraps paths in quotes; both are handled.
# ===========================================
"""Email source: Google Takeout mbox files."""

from __future__ import annotations

import csv
import logging
import mailbox
from email.header import decode_header, make_header
from pathlib import Path
from typing import TYPE_CHECKING

from .records import Email

if TYPE_CHECKING:
	from collections.abc import Iterator

log = logging.getLogger(__name__)

MBOX_SUFFIX = ".mbox"
LIST_SUFFIX = ".txt"


def _listed_files(path: Path) -> list[Path]:
	if not path.is_file():
		msg = f"input list not found: {path}"
		raise ValueError(msg)
	files = []
	for line in path.read_text(encoding="utf-8-sig").splitlines():
		entry = line.strip().strip('"').strip()
		if entry and not entry.startswith("#"):
			files.append(path.parent / entry)
	return files


def input_files(path: Path) -> list[Path]:
	"""The .mbox files named by `path`: the file itself, or every path listed in a .txt file.

	List lines: blank lines and lines starting with # are skipped; relative paths are
	relative to the list file. Raises ValueError with a readable message on bad input.
	"""
	suffix = path.suffix.lower()
	if suffix == MBOX_SUFFIX:
		files = [path]
	elif suffix == LIST_SUFFIX:
		files = _listed_files(path)
	else:
		msg = f"input must be a {MBOX_SUFFIX} file or a {LIST_SUFFIX} list of {MBOX_SUFFIX} files: {path}"
		raise ValueError(msg)
	seen: dict[Path, None] = {}
	accounts: dict[str, Path] = {}
	for f in files:
		full = f.resolve()
		if full in seen:
			continue
		if full.suffix.lower() != MBOX_SUFFIX:
			msg = f"not a {MBOX_SUFFIX} file: {f}"
			raise ValueError(msg)
		if not full.is_file():
			msg = f"input file not found: {f}"
			raise ValueError(msg)
		if full.stem in accounts:
			msg = f"two inputs share the account name {full.stem!r}: {accounts[full.stem]} and {full}"
			raise ValueError(msg)
		seen[full] = None
		accounts[full.stem] = full
	if not seen:
		msg = f"no input files listed in {path}"
		raise ValueError(msg)
	return list(seen)


SNIPPET_LEN = 200
# Takeout system labels; user labels are everything else.
MBOX_SYSTEM_LABELS = frozenset(
	{
		"inbox",
		"sent",
		"important",
		"unread",
		"opened",
		"starred",
		"archived",
		"spam",
		"trash",
		"bin",  # Trash in UK-English Gmail
		"chat",
		"drafts",
		"draft",
	}
)
# Gmail inbox categories ("Category promotions", "Category purchases", ...); Google
# adds new ones over time, so match the prefix rather than listing them.
MBOX_CATEGORY_PREFIX = "category "


def _is_system_label(label: str) -> bool:
	low = label.lower()
	return low in MBOX_SYSTEM_LABELS or low.startswith(MBOX_CATEGORY_PREFIX)


def _decode(value: str | None) -> str:
	if not value:
		return ""
	value = value.replace("\r", "").replace("\n", "")
	try:
		return str(make_header(decode_header(value)))
	except (UnicodeDecodeError, LookupError, ValueError):
		return value


def _collapse(text: str, limit: int = SNIPPET_LEN) -> str:
	return " ".join(text.split())[:limit]


def parse_gmail_labels(value: str) -> tuple[str, ...]:
	if not value:
		return ()
	row = next(csv.reader([_decode(value)], skipinitialspace=True), [])
	return tuple(x.strip() for x in row if x.strip() and not _is_system_label(x.strip()))


def _plain_text(msg: mailbox.mboxMessage) -> str:
	parts = msg.walk() if msg.is_multipart() else [msg]
	for part in parts:
		if part.get_content_type() == "text/plain" and not part.get_filename():
			payload = part.get_payload(decode=True)
			if isinstance(payload, bytes):
				try:
					return payload.decode(part.get_content_charset() or "utf-8", errors="replace")
				except LookupError:  # unknown charset name in the header: read as UTF-8 rather than drop the email
					return payload.decode("utf-8", errors="replace")
	return ""


def iter_mbox(path: Path, account: str, skipped: list[str] | None = None) -> Iterator[Email]:
	"""Emails in a Takeout mbox; unreadable messages are logged and, if given, added to `skipped`."""
	box = mailbox.mbox(str(path), create=False)
	try:
		for key, msg in box.iteritems():
			try:
				body = _plain_text(msg)
				yield Email(
					account=account,
					msg_id=_decode(msg.get("Message-ID")) or f"{path.name}:{key}",
					sender=_decode(msg.get("From")),
					subject=_decode(msg.get("Subject")),
					snippet=_collapse(body),
					list_id=_decode(msg.get("List-Id")),
					labels=parse_gmail_labels(msg.get("X-Gmail-Labels", "")),
					date=_decode(msg.get("Date")),
				)
			except (ValueError, LookupError, AttributeError, csv.Error) as e:
				log.warning("Skipping unreadable message %s: %s", key, e)
				if skipped is not None:
					skipped.append(f"{key}: {type(e).__name__}")
	finally:
		box.close()
