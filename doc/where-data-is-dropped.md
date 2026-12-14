# Where data is dropped

This file explains the steps where data is dropped between reading your mail and training the classifier: where emails are skipped or left out, where labels are removed or not used, and where emails are set aside for testing. Each step links to the code and its comments that explain the choice.

Line numbers are as of 2026-12-14; they may move as the code changes.

In this code, ground-truth labels are lost or set aside in **five places**, plus one place where *words* (not emails) are dropped before training. In pipeline order:

## 1. Unreadable messages are skipped while reading

[read_mailbox.R lines 756-786](../R/read_mailbox.R#L756-L786), with the explanation in [read_mailbox.R lines 15-20](../R/read_mailbox.R#L15-L20)

- If one of the headers that are read (From, Subject, Message-ID, List-Id, Date, X-Gmail-Labels) contains raw non-ASCII bytes, the email is skipped and logged as `AttributeError`. This matches the Python version, so both see the same emails.
- If an encoded word in those headers can't be decoded, the email is skipped and logged as `HeaderParseError`. The Python version would crash here.
- The comment admits a cost: *"this drops mail whose labels carry raw non-ASCII text (known issue)"*.
- The count appears in the run log ("N skipped", [main.R lines 52-62](../R/main.R#L52-L62)).

## 2. Gmail's own labels are removed, keeping only yours

[read_mailbox.R lines 62-68](../R/read_mailbox.R#L62-L68), [read_mailbox.R lines 126-129](../R/read_mailbox.R#L126-L129), [read_mailbox.R lines 497-503](../R/read_mailbox.R#L497-L503)

- Removed: Inbox, Sent, Important, Unread, Opened, Starred, Archived, Spam, Trash, Bin, Chat, Drafts, and anything starting with "Category ".
- Every other label counts as yours.
- Edge case 44 confirms that a label like "Important stuff" is kept.

## 3. Emails with no label of yours are left out

[read_mailbox.R line 757](../R/read_mailbox.R#L757), [main.R lines 47-69](../R/main.R#L47-L69), [outputs.R lines 32-40](../R/outputs.R#L32-L40), [main.R lines 159-164](../R/main.R#L159-L164)

- An email left with no labels of yours after step 2 is dropped from the headers alone, before its body is read.
- Each one is listed in `excluded_<dt>.csv` (account and Message-ID only), and the log says "Left out N of M emails without a user label".
- This is the main drop, and the run step is called "Remove unlabelled mail".

## 4. Each email keeps only one label for training

[records.R lines 315-329](../R/records.R#L315-L329)

- `clean_labels()` trims blanks and stray `/` and removes duplicates.
- `primary_label()` then keeps **one** label per email: the deepest path first (most `/`), then alphabetical order to break ties.
- So for an email labelled `80 receipts` and `80 receipts/Grab`, only `80 receipts/Grab` is trained on. Your other labels on that email are ignored for training. This is the least visible drop: nothing is logged.
- [model.R lines 180-184](../R/model.R#L180-L184) then trains only on emails whose chosen label isn't empty.

## 5. The train/test split sets emails aside; it doesn't drop them

[main.R lines 71-81](../R/main.R#L71-L81)

- For each label, the first email always goes to training, plus a random share of the rest, so that about 75% train.
- Every other email is held back for testing, which is where it gets predicted and scored.
- A label with only one email therefore lands entirely in training and is never tested.

## Not emails: rare words are dropped

[model.R lines 36-37](../R/model.R#L36-L37), [model.R lines 79-85](../R/model.R#L79-L85)

- Words that appear in fewer than 2 training emails are dropped from the vocabulary.
- Sender, domain and mailing-list tokens are always kept, so a sender seen once is still recognised.

## No minimum count per label

There's no rule that drops a label with too few emails. Low-count labels only make the shortcut rules ([model.R lines 28-29](../R/model.R#L28-L29)) less likely to kick in: a sender rule needs at least 3 emails, 90% of them with the same label.

## Where to look first

Of these, step 4 is the one to look at if training counts seem lower than the number of labels you applied: it silently uses one label per email.
