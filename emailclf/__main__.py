# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Model output only: trains on the labelled emails of the input and writes the
#       predictions for the unlabelled ones to predictions_<dt>.csv. No evaluation.
# WARNING: The CSV holds account, Message-ID and prediction only; never write senders,
#          subjects or snippets to disk (the mail is private).
# NOTE: A lock file beside the output folder stops two runs writing there at once.
# WARNING: Runs stay offline: the Guard blocks network calls and hashes the mbox files before
#          and after; exit 4 (with io_manifest_<dt>.json) means mail changed or network was tried.
# ===========================================
"""Train the email classifier on labelled mail and predict labels for the rest."""

from __future__ import annotations

import argparse
import csv
import logging
import sys
from datetime import datetime
from pathlib import Path

from filelock import FileLock, Timeout

from .guard import Guard
from .model import Classifier
from .records import Email, primary_label
from .sources import input_files, iter_mbox

log = logging.getLogger(__name__)


def load(mboxes: list[Path]) -> list[Email]:
	emails: list[Email] = []
	for path in mboxes:
		skipped: list[str] = []
		mine = list(iter_mbox(path, path.stem, skipped))
		log.info("%s: %d emails, %d skipped", path.name, len(mine), len(skipped))
		emails += mine
	return emails


def predict(emails: list[Email], path: Path) -> tuple[int, int]:
	"""Write predictions for the unlabelled emails to `path`. Returns (trained on, predicted)."""
	labelled = [e for e in emails if primary_label(e.labels)]
	todo = [e for e in emails if not primary_label(e.labels)]
	if not labelled:
		msg = "no labelled emails to train on"
		raise ValueError(msg)
	preds = Classifier().fit(labelled).predict(todo)
	with path.open("w", newline="", encoding="utf-8") as f:
		w = csv.writer(f)
		w.writerow(["account", "msg_id", "predicted_label", "confidence", "source", "new_sub_label"])
		for e, p in zip(todo, preds, strict=True):
			w.writerow([e.account, e.msg_id, p.label, f"{p.confidence:.3f}", p.source, p.new_sub])
	return len(labelled), len(todo)


def main(argv: list[str] | None = None) -> int:
	ap = argparse.ArgumentParser(prog="emailclf", description=__doc__)
	ap.add_argument("input", help="a .mbox file, or a .txt file listing .mbox files (one per line)")
	ap.add_argument("--out-dir", default="output", help="output folder (default: ./output)")
	args = ap.parse_args(argv)
	logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
	out = Path(args.out_dir)
	stamp = datetime.now().astimezone().strftime("%Y%m%d_%H%M%S")
	with Guard() as guard:
		try:
			mboxes = input_files(Path(args.input))
		except ValueError as e:
			ap.error(str(e))
		guard.add_inputs(mboxes)
		code = _run(mboxes, out, out / f"predictions_{stamp}.csv")
	manifest = out / f"io_manifest_{stamp}.json"
	guard.write_manifest(manifest)
	if not guard.manifest()["mail_unchanged"] or guard.network_attempts:
		print(f"WARNING: safety check failed, see {manifest}", file=sys.stderr)
		return 4
	return code


def _run(mboxes: list[Path], out: Path, path: Path) -> int:
	out.mkdir(parents=True, exist_ok=True)
	try:
		with FileLock(out.with_suffix(".lock"), timeout=1):
			n_train, n_pred = predict(load(mboxes), path)
	except Timeout:
		print("Another emailclf run is in progress.", file=sys.stderr)
		return 3
	except ValueError as e:
		print(f"Cannot train: {e}", file=sys.stderr)
		return 2
	print(f"Trained on {n_train}, predicted {n_pred} unlabelled emails -> {path}")
	return 0


if __name__ == "__main__":
	sys.exit(main())
