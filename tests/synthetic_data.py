# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# WARNING: TEST DATA ONLY. Made-up emails that mimic the label scheme (numbered top
#          labels, sender sub-labels, account-specific senders). Lives in tests/ so
#          the emailclf package cannot use it: results come from real mail only.
# ===========================================
"""Synthetic email generator."""

from __future__ import annotations

import hashlib
import mailbox
import random
from datetime import UTC, datetime, timedelta
from email.message import EmailMessage
from email.utils import format_datetime
from pathlib import Path

from emailclf.records import Email

# top label -> (uses sender sub-label, [(display name, domain, accounts)], subjects)
SCHEME: dict[str, tuple[bool, list[tuple[str, str, str]], list[str]]] = {
	"90 ads": (
		True,
		[("Grab", "grab.com", "AB"), ("Etsy", "etsy.com", "AB"), ("Shopee", "shopee.sg", "AB"), ("DBS", "dbs.com", "A")],
		["Big sale this weekend only", "{n}% off just for you", "New arrivals you will love", "Last chance: deals end tonight"],
	),
	"80 receipts": (
		True,
		[("Grab", "grab.com", "AB"), ("Shopee", "shopee.sg", "AB"), ("DBS", "dbs.com", "A"), ("OCBC", "ocbc.com", "B")],
		["Your receipt for order {n}", "Payment of SGD {n}.00 received", "Your e-receipt", "Transaction confirmation {n}"],
	),
	"70 notifications": (
		True,
		[("OCBC", "ocbc.com", "B"), ("DBS", "dbs.com", "A"), ("AWS", "aws.amazon.com", "AB")],
		[
			"Your monthly statement is ready",
			"Notice: scheduled maintenance",
			"Your bill for this month",
			"Important update to your account",
		],
	),
	"1 security: account activity": (
		False,
		[("Google", "accounts.google.com", "AB"), ("Microsoft", "microsoft.com", "AB")],
		["New sign-in on Windows device", "Security alert for your account", "Someone signed in from a new device"],
	),
	"20 order status": (
		False,
		[("Shopee", "shopee.sg", "AB"), ("Lazada", "lazada.sg", "AB")],
		["Your order {n} has shipped", "Order {n} is out for delivery", "Your parcel has been delivered"],
	),
	"19 convos enquiries": (
		False,
		[("Alex Lim", "gmail.com", "AB"), ("Help Desk", "support.helpdesk-mail.org", "AB")],
		["Question about your listing", "Enquiry regarding availability", "Re: can you tell me more?"],
	),
}


def generate(n: int, seed: int = 0, accounts: tuple[str, str] = ("a@example.com", "b@example.com")) -> list[Email]:
	# Test data only: a non-cryptographic generator is fine.
	rng = random.Random(seed)  # noqa: S311  # nosec B311
	tops = list(SCHEME)
	out = []
	for i in range(n):
		top = rng.choice(tops)
		use_sub, senders, subjects = SCHEME[top]
		name, dom, accs = rng.choice(senders)
		acc = accounts[0] if rng.choice(accs) == "A" else accounts[1]
		subject = rng.choice(subjects).format(n=rng.randint(10, 9999))
		local = name.lower().replace(" ", ".") if dom == "gmail.com" else rng.choice(["no-reply", "info", "news"])
		out.append(
			Email(
				account=acc,
				msg_id=f"syn{i}",
				sender=f"{name} <{local}@{dom}>",
				subject=subject,
				snippet=f"{subject}. Hello, this is a message from {name}.",
				labels=(f"{top}/{name}" if use_sub else top,),
			)
		)
	return out


def write_mbox(path: Path, emails: list[Email], realistic: bool = True) -> Path:
	"""Write made-up emails to an mbox for CLI tests (TEST DATA ONLY).

	realistic=True gives each message its own Message-ID and Date, so the run's
	synthetic-data detector lets it through and the rest of the pipeline can be tested.
	realistic=False writes them as a careless generator would (no Date, numbered IDs).
	"""
	box = mailbox.mbox(str(path))
	base = datetime(2025, 1, 1, tzinfo=UTC)
	try:
		for i, e in enumerate(emails):
			m = EmailMessage()
			m["From"] = e.sender
			m["Subject"] = e.subject
			if realistic:
				digest = hashlib.sha1(f"{path.name}|{i}|{e.subject}".encode(), usedforsecurity=False).hexdigest()
				m["Message-ID"] = f"<{digest}@{e.domain or 'mail.local'}>"
				m["Date"] = format_datetime(base + timedelta(minutes=37 * i))
			else:
				m["Message-ID"] = f"<{i}@example.com>"
			if e.labels:
				m["X-Gmail-Labels"] = ",".join(f'"{x}"' if "," in x else x for x in e.labels)
			m.set_content(e.snippet or "hello")
			box.add(m)
	finally:
		box.close()
	return path
