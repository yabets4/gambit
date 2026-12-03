"""FSRS-5 spaced-repetition scheduler (the algorithm Anki uses), no dependencies.

Ratings: 1 Again (wrong), 2 Hard (needed a hint), 3 Good (right first try), 4 Easy.
A card is the user's move in one repertoire position.
"""
from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Optional

W = [0.40255, 1.18385, 3.173, 15.69105, 7.1949, 0.5345, 1.4604, 0.0046, 1.54575, 0.1192,
     1.01925, 1.9395, 0.11, 0.29605, 2.2698, 0.2315, 2.9898, 0.51655, 0.6621]
DECAY = -0.5
FACTOR = 19 / 81
RETENTION = 0.9
DAY = 86400
RELEARN_SECONDS = 10 * 60      # a missed move comes back in the same session
MAX_INTERVAL_DAYS = 365

NEW, LEARNING, REVIEW, RELEARNING = 0, 1, 2, 3


@dataclass
class Card:
    due: int = 0
    stability: float = 0.0
    difficulty: float = 0.0
    reps: int = 0
    lapses: int = 0
    state: int = NEW
    last_review: Optional[int] = None


def retrievability(elapsed_days: float, stability: float) -> float:
    if stability <= 0:
        return 0.0
    return (1 + FACTOR * elapsed_days / stability) ** DECAY


def _init_difficulty(g: int) -> float:
    return min(10.0, max(1.0, W[4] - math.exp(W[5] * (g - 1)) + 1))


def _next_difficulty(d: float, g: int) -> float:
    delta = -W[6] * (g - 3)
    d2 = d + delta * (10 - d) / 9               # linear damping
    d3 = W[7] * _init_difficulty(4) + (1 - W[7]) * d2   # mean reversion
    return min(10.0, max(1.0, d3))


def _recall_stability(d: float, s: float, r: float, g: int) -> float:
    hard = W[15] if g == 2 else 1.0
    easy = W[16] if g == 4 else 1.0
    return s * (math.exp(W[8]) * (11 - d) * s ** -W[9] * (math.exp(W[10] * (1 - r)) - 1) * hard * easy + 1)


def _forget_stability(d: float, s: float, r: float) -> float:
    return min(s, W[11] * d ** -W[12] * ((s + 1) ** W[13] - 1) * math.exp(W[14] * (1 - r)))


def _short_term_stability(s: float, g: int) -> float:
    return s * math.exp(W[17] * (g - 3 + W[18]))


def interval_days(stability: float) -> int:
    days = stability / FACTOR * (RETENTION ** (1 / DECAY) - 1)
    return int(min(MAX_INTERVAL_DAYS, max(1, round(days))))


def review(card: Card, rating: int, now: int) -> Card:
    """Return the card after one answer at unix time `now`."""
    g = min(4, max(1, int(rating)))
    c = Card(**card.__dict__)
    if c.state == NEW or c.reps == 0:
        c.stability = W[g - 1]
        c.difficulty = _init_difficulty(g)
    else:
        elapsed = max(0.0, (now - (c.last_review or now)) / DAY)
        if elapsed < 1:          # same day: short-term formula
            c.stability = _short_term_stability(c.stability, g)
        else:
            r = retrievability(elapsed, c.stability)
            c.stability = (_forget_stability(c.difficulty, c.stability, r) if g == 1
                           else _recall_stability(c.difficulty, c.stability, r, g))
        c.difficulty = _next_difficulty(c.difficulty, g)
    c.stability = max(0.1, c.stability)
    c.reps += 1
    if g == 1:
        if c.state == REVIEW:
            c.lapses += 1
        c.state = RELEARNING if c.state in (REVIEW, RELEARNING) else LEARNING
        c.due = now + RELEARN_SECONDS
    else:
        c.state = REVIEW
        c.due = now + interval_days(c.stability) * DAY
    c.last_review = now
    return c
