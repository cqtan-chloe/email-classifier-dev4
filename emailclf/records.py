# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Email holds only what classification needs (headers + short snippet).
#       Never add full bodies: the privacy rule is that email text stays in memory.
# GOTCHA: Gmail ignores dots in addresses; sender keys are lower-cased but dots kept,
#         because other providers do not ignore them.
# GOTCHA: A message may carry several user labels (e.g. parent and child).
#         primary_label() picks the most specific one deterministically.
# ===========================================
"""Email record and label helpers."""

from __future__ import annotations

from dataclasses import dataclass
from email.utils import parseaddr

SEP = "/"


@dataclass(frozen=True, slots=True)
class Email:
	account: str
	msg_id: str
	sender: str
	subject: str
	snippet: str
	list_id: str = ""
	labels: tuple[str, ...] = ()
	date: str = ""

	@property
	def address(self) -> str:
		# parseaddr("Just A Name") returns a fake address ("Just"); require an "@".
		addr = parseaddr(self.sender)[1].strip().lower()
		return addr if "@" in addr else ""

	@property
	def display_name(self) -> str:
		name = parseaddr(self.sender)[0].strip()
		if name:
			return name
		addr = self.address
		return addr.split("@", 1)[0] if addr else self.sender.strip()

	@property
	def domain(self) -> str:
		addr = self.address
		return addr.rsplit("@", 1)[1] if addr else ""


def clean_labels(labels: tuple[str, ...] | list[str]) -> set[str]:
	"""User labels without blanks or stray separators at either end."""
	return {c for x in labels if x and (c := x.strip().strip(SEP))}


def primary_label(labels: tuple[str, ...] | list[str]) -> str:
	"""Most specific user label: deepest path first, then alphabetical for stability."""
	clean = clean_labels(labels)
	if not clean:
		return ""
	return min(clean, key=lambda x: (-x.count(SEP), x))


def split_label(label: str) -> tuple[str, str]:
	"""'80 receipts/Grab/Grab Food' -> ('80 receipts', 'Grab/Grab Food')."""
	top, _, sub = label.partition(SEP)
	return top, sub
