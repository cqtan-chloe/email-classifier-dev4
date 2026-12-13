# ==== MAINTENANCE NOTES - DO NOT DELETE ====
# NOTE: Two stages. (1) top-level label: sender rule if the sender is consistent,
#       else TF-IDF + logistic regression. (2) sub-label: per-account lookup by
#       sender address, then domain; otherwise suggest a new sender sub-label.
#       A sender that uses several sub-labels (e.g. Grab receipts) gets its
#       sub-label from a second text model, limited to that sender's sub-labels.
# NOTE: Top-level labels are learned across both accounts; sub-labels are per account
#       (e.g. DBS sub-labels exist only in the account linked to DBS).
# GOTCHA: Sender rules must be learned from training data only, never the test split,
#         or evaluation accuracy is inflated.
# ===========================================
"""Two-stage email classifier."""

from __future__ import annotations

from collections import Counter, defaultdict
from dataclasses import dataclass
from typing import TYPE_CHECKING

import numpy as np
from scipy.sparse import csr_matrix
from sklearn.feature_extraction.text import TfidfVectorizer
from sklearn.linear_model import LogisticRegression

from .records import SEP, Email, primary_label, split_label

if TYPE_CHECKING:
	from collections.abc import Sequence

RULE_MIN_COUNT = 3
RULE_MIN_SHARE = 0.9
# A top label "uses sender sub-labels" when most of its messages have one.
SUB_USE_SHARE = 0.5
# Keeps "@", "." and "-" inside tokens so prefixed sender tokens stay whole.
WORD_PATTERN = r"(?u)[\w@.\-]{2,}"


def features(e: Email) -> str:
	# Sender tokens are prefixed so they never collide with words in the subject.
	dom = e.domain
	parts = [f"zaddr_{e.address}", f"zdom_{dom}", f"zlist_{e.list_id.strip('<>')}" if e.list_id else ""]
	parts += [f"zdomp_{p}" for p in dom.split(".")[:-1] if p]
	return " ".join([*parts, e.display_name, e.subject, e.subject, e.snippet])


@dataclass(frozen=True, slots=True)
class Prediction:
	label: str
	top: str
	confidence: float
	source: str  # "rule" or "model"
	new_sub: bool  # sub-label is a suggestion that does not exist yet in that account


def _majority(c: Counter[str]) -> tuple[str, float, int]:
	(value, n), total = c.most_common(1)[0], sum(c.values())
	return value, n / total, total


class Classifier:
	def __init__(self) -> None:
		self.vec = TfidfVectorizer(sublinear_tf=True, ngram_range=(1, 2), min_df=1, token_pattern=WORD_PATTERN, lowercase=True)
		# "balanced" stops the dominant "90 ads" label from swallowing small labels.
		self.clf = LogisticRegression(max_iter=3000, C=30.0, class_weight="balanced")
		self.sub_clf = LogisticRegression(max_iter=3000, C=30.0)
		self.rules: dict[str, str] = {}
		self.sub_by_addr: dict[tuple[str, str, str], str] = {}
		self.sub_by_dom: dict[tuple[str, str, str], str] = {}
		# Senders that use several sub-labels in one top label (e.g. Grab receipts):
		# the sub-label is chosen by sub_clf among these choices only.
		self.sub_choices: dict[tuple[str, str, str], frozenset[str]] = {}
		self.sub_model = False
		self.sub_tops: set[str] = set()
		self.single_top: str | None = None

	def fit(self, emails: Sequence[Email]) -> Classifier:
		data = [(e, primary_label(e.labels)) for e in emails]
		data = [(e, lab) for e, lab in data if lab]
		if not data:
			msg = "No labelled emails to train on"
			raise ValueError(msg)
		tops = [split_label(lab)[0] for _, lab in data]
		subs = [split_label(lab)[1] for _, lab in data]

		by_sender: dict[str, Counter[str]] = defaultdict(Counter)
		addr_sub: dict[tuple[str, str, str], Counter[str]] = defaultdict(Counter)
		dom_sub: dict[tuple[str, str, str], Counter[str]] = defaultdict(Counter)
		has_sub: dict[str, Counter[bool]] = defaultdict(Counter)
		for (e, _), top, sub in zip(data, tops, subs, strict=True):
			if e.address:
				by_sender[e.address][top] += 1
				addr_sub[e.account, top, e.address][sub] += 1
			if e.domain:
				dom_sub[e.account, top, e.domain][sub] += 1
			has_sub[top][bool(sub)] += 1

		self.rules = {}
		for addr, c in by_sender.items():
			top, share, n = _majority(c)
			if n >= RULE_MIN_COUNT and share >= RULE_MIN_SHARE:
				self.rules[addr] = top
		self.sub_by_addr = {k: _majority(c)[0] for k, c in addr_sub.items()}
		self.sub_by_dom = {k: _majority(c)[0] for k, c in dom_sub.items()}
		self.sub_choices = {k: frozenset(c) for k, c in addr_sub.items() if len(c) > 1}
		self.sub_tops = {t for t, c in has_sub.items() if c[True] / sum(c.values()) >= SUB_USE_SHARE}

		x = csr_matrix(self.vec.fit_transform([features(e) for e, _ in data]))
		# LogisticRegression needs two classes; with one, every prediction is that class.
		self.single_top = tops[0] if len(set(tops)) == 1 else None
		if self.single_top is None:
			self.clf.fit(x, tops)
		rows = [i for i, (e, _) in enumerate(data) if (e.account, tops[i], e.address) in self.sub_choices]
		self.sub_model = len({subs[i] for i in rows}) > 1
		if self.sub_model:
			self.sub_clf.fit(x[rows], [subs[i] for i in rows])
		return self

	def _sub(self, e: Email, top: str, proba: dict[str, float] | None) -> tuple[str, bool]:
		key = (e.account, top, e.address)
		choices = self.sub_choices.get(key)
		if choices and proba is not None:
			return max(choices, key=lambda s: proba.get(s, 0.0)), False
		sub = self.sub_by_addr.get(key)
		if sub is None:
			sub = self.sub_by_dom.get((e.account, top, e.domain))
		if sub is not None:
			return sub, False
		if top in self.sub_tops and e.display_name:
			return e.display_name.replace(SEP, " "), True
		return "", False

	def top_scores(self, emails: Sequence[Email], x: csr_matrix | None = None) -> tuple[list[str], np.ndarray, list[str]]:
		"""(main categories, score per email and category, source per email). Sender-rule emails score 1 for their rule."""
		classes = [self.single_top] if self.single_top is not None else [str(c) for c in self.clf.classes_]
		scores = np.zeros((len(emails), len(classes)))
		sources = ["model"] * len(emails)
		if not emails:
			return classes, scores, sources
		col = {c: j for j, c in enumerate(classes)}
		need = []
		for i, e in enumerate(emails):
			if e.address in self.rules:
				scores[i, col[self.rules[e.address]]] = 1.0  # rule tops come from training, so always a class
				sources[i] = "rule"
			elif self.single_top is not None:
				scores[i, 0] = 1.0
			else:
				need.append(i)
		if need:
			x = x if x is not None else csr_matrix(self.vec.transform([features(e) for e in emails]))
			scores[need] = self.clf.predict_proba(x[need])
		return classes, scores, sources

	def predict(self, emails: Sequence[Email]) -> list[Prediction]:
		if not emails:
			return []
		x = csr_matrix(self.vec.transform([features(e) for e in emails]))
		classes, scores, sources = self.top_scores(emails, x)
		best = scores.argmax(axis=1)
		tops = [(classes[j], float(scores[i, j]), sources[i]) for i, j in enumerate(best)]
		multi = [i for i, (e, (top, _, _)) in enumerate(zip(emails, tops, strict=True)) if (e.account, top, e.address) in self.sub_choices]
		sub_proba: dict[int, dict[str, float]] = {}
		if multi and self.sub_model:
			names = [str(c) for c in self.sub_clf.classes_]
			for i, row in zip(multi, self.sub_clf.predict_proba(x[multi]), strict=True):
				sub_proba[i] = dict(zip(names, (float(v) for v in row), strict=True))
		out = []
		for i, (e, (top, conf, src)) in enumerate(zip(emails, tops, strict=True)):
			sub, new = self._sub(e, top, sub_proba.get(i))
			out.append(Prediction(f"{top}{SEP}{sub}" if sub else top, top, conf, src, new))
		return out
