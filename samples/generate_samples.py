# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Single source of truth for the sample data: writes sample_account_a.mbox,
#       sample_account_b.mbox and manifest.csv together, so they cannot drift apart.
#       tests/test_samples.py regenerates them and fails if the committed files differ.
# WARNING: Made-up data only. Labels and senders are generic (Shopping/StoreA,
#          Bank/BankX); never copy real labels or senders in here.
# GOTCHA: Messages are written as raw bytes with a fixed From_ line so the output is
#         byte-for-byte reproducible and edge cases (folded headers) stay exactly as written.
# ===========================================
"""Generate the sample mailboxes and their manifest. Usage: python samples/generate_samples.py [OUT_DIR]"""

from __future__ import annotations

import csv
import mailbox
import sys
import time
from pathlib import Path

FROM_LINE_TIME = time.gmtime(0)
MANIFEST_COLUMNS = ["case", "file", "msg_id", "scenario", "requirement", "expected"]

# (case, account file, msg_id, scenario, requirement, expected, raw headers, body)
# expected: ";"-separated key=value checks; labels are "|"-joined ("" = no user label).
CASES: list[tuple[str, str, str, str, str, str, str, bytes]] = [
	(
		"01",
		"a",
		"<c01@sample>",
		"plain message with one sub-label",
		"R4",
		"labels=Shopping/StoreA;address=deals@storea.example",
		"From: StoreA <deals@storea.example>\nSubject: Weekend sale\nX-Gmail-Labels: Inbox,Shopping/StoreA\n",
		b"Big weekend sale on everything.\n",
	),
	(
		"02",
		"a",
		"<c02@sample>",
		"label line folded over two lines",
		"R5",
		"labels=Shopping/StoreA Weekly Deals",
		"From: StoreA <news@storea.example>\nSubject: This week\nX-Gmail-Labels: Inbox,Opened,\n Shopping/StoreA Weekly\n Deals\n",
		b"Weekly deals.\n",
	),
	(
		"03",
		"a",
		"<c03@sample>",
		"label containing a comma (quoted)",
		"R5",
		"labels=Bills/Power, Water",
		'From: Utility <bills@utility.example>\nSubject: Your bill\nX-Gmail-Labels: "Bills/Power, Water",Important\n',
		b"Your monthly bill is ready.\n",
	),
	(
		"04",
		"a",
		"<c04@sample>",
		"Gmail system labels only (Inbox, Bin, Category ...)",
		"R5",
		"labels=",
		"From: Someone <someone@example.org>\nSubject: Hello\nX-Gmail-Labels: Inbox,Bin,Category purchases,Unread\n",
		b"Hi.\n",
	),
	(
		"05",
		"a",
		"<c05@sample>",
		"no subject and empty body",
		"R10",
		"labels=Notices;subject=",
		"From: Notices <notices@example.org>\nX-Gmail-Labels: Notices\n",
		b"",
	),
	(
		"06",
		"a",
		"<c06@sample>",
		"sender with a name but no address",
		"R10",
		"labels=People/Unknown;address=",
		"From: Just A Name\nSubject: Note\nX-Gmail-Labels: People/Unknown\n",
		b"A note.\n",
	),
	(
		"07",
		"b",
		"<c07@sample>",
		"sender that exists only in account b",
		"R4",
		"labels=Bank/BankX;address=alerts@bankx.example",
		"From: BankX <alerts@bankx.example>\nSubject: Statement ready\nX-Gmail-Labels: Bank/BankX\n",
		b"Your statement is ready.\n",
	),
	(
		"08",
		"b",
		"<c08@sample>",
		"encoded subject (UTF-8, base64)",
		"R10",
		"labels=Travel/AirlineY;subject=Flight booked",
		"From: AirlineY <trips@airliney.example>\nSubject: =?UTF-8?B?RmxpZ2h0IGJvb2tlZA==?=\nX-Gmail-Labels: Travel/AirlineY\n",
		b"Booking confirmed.\n",
	),
	(
		"09",
		"b",
		"<c09@sample>",
		"one sender, two sub-labels (first)",
		"R4",
		"labels=Rides/RideZ Food",
		"From: RideZ <receipts@ridez.example>\nSubject: Your food order receipt\nX-Gmail-Labels: Rides/RideZ Food\n",
		b"Thanks for your food order.\n",
	),
	(
		"10",
		"b",
		"<c10@sample>",
		"one sender, two sub-labels (second)",
		"R4",
		"labels=Rides/RideZ Car",
		"From: RideZ <receipts@ridez.example>\nSubject: Your car trip receipt\nX-Gmail-Labels: Rides/RideZ Car\n",
		b"Thanks for riding with us.\n",
	),
	(
		"11",
		"b",
		"<c11@sample>",
		"body in a non-UTF-8 charset (ISO-8859-1)",
		"R10",
		"labels=People/Friend;address=friend@example.net",
		"From: Friend <friend@example.net>\nSubject: Coffee\nX-Gmail-Labels: People/Friend\nContent-Type: text/plain; charset=iso-8859-1\n",
		"Café tomorrow?\n".encode("iso-8859-1"),
	),
]


def build(out_dir: Path) -> list[Path]:
	out_dir.mkdir(parents=True, exist_ok=True)
	written = []
	for acc in ("a", "b"):
		path = out_dir / f"sample_account_{acc}.mbox"
		path.unlink(missing_ok=True)
		box = mailbox.mbox(str(path))
		try:
			for _case, file, msg_id, _scn, _req, _exp, headers, body in CASES:
				if file != acc:
					continue
				msg = mailbox.mboxMessage(f"Message-ID: {msg_id}\n{headers}\n".encode("ascii") + body)
				msg.set_from("sample@example.invalid", FROM_LINE_TIME)
				box.add(msg)
			box.flush()
		finally:
			box.close()
		written.append(path)
	manifest = out_dir / "manifest.csv"
	with manifest.open("w", newline="", encoding="utf-8") as f:
		w = csv.writer(f, lineterminator="\n")
		w.writerow(MANIFEST_COLUMNS)
		for case, file, msg_id, scn, req, exp, _h, _b in CASES:
			w.writerow([case, f"sample_account_{file}.mbox", msg_id, scn, req, exp])
	written.append(manifest)
	return written


if __name__ == "__main__":
	for p in build(Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).parent):
		print(p)
