import base64
from math import isfinite, log10, sqrt
from operator import mul
from statistics import median


def unpack(encoded):
    data = base64.b64decode(encoded, validate=True)
    if len(data) != 300 * 6:
        raise ValueError('unexpected reference length')
    return [tuple(value / 2 - 120 for value in data[i:i + 6]) for i in range(0, len(data), 6)]


def microphone_db(cells):
    if len(cells) < 600 or len(cells) > 2_160:
        raise ValueError('incomplete microphone interval')
    if any(len(row) != 6 or any(not isfinite(v) or not 0 <= v <= 10 for v in row) for row in cells):
        raise ValueError('invalid microphone energy')
    return [tuple(10 * log10(max(1e-12, (a + b) / 2)) for a, b in zip(left, right))
            for left, right in zip(cells[::2], cells[1::2])]


class WindowSearch:
    def __init__(self, sample):
        self.columns = list(zip(*sample))
        self.length = len(sample)
        self.width = 60
        self.norm = {}
        for k in range(1, 5):
            col = self.columns[k]
            norms = []
            for i in range(self.length - self.width + 1):
                window = col[i:i + self.width]
                mean = sum(window) / self.width
                norms.append(sqrt(sum((v - mean) ** 2 for v in window)))
            self.norm[k] = norms

    def locate(self, reference, start):
        scores = [0.0] * (self.length - self.width + 1)
        bands = 0
        for k in range(1, 5):
            values = [row[k] for row in reference[start:start + self.width]]
            mean = sum(values) / self.width
            centered = [v - mean for v in values]
            length = sqrt(sum(v * v for v in centered))
            if mean < -78 or length < 1.6 * sqrt(self.width):
                continue
            bands += 1
            col = self.columns[k]
            for i, norm in enumerate(self.norm[k]):
                if norm >= sqrt(self.width):
                    scores[i] += sum(map(mul, centered, col[i:i + self.width])) / (length * norm)
        if bands < 2:
            return None
        peak = max(range(len(scores)), key=scores.__getitem__)
        score = scores[peak] / bands
        rival = max((s / bands for i, s in enumerate(scores) if abs(peak - i) > 10), default=1)
        if score < .83 or score - rival < .055:
            return None
        return (peak - start) * 40, round(score, 3)

    def side(self, reference):
        matches = [self.locate(reference, start) for start in range(0, 241, 60)]
        return [m for m in matches if m is not None]


def score(cells, left, right):
    search = WindowSearch(microphone_db(cells))
    tail = search.side(unpack(left['tail']))
    head = search.side(unpack(right['head']))
    result = {'tail_matches': len(tail), 'head_matches': len(head), 'outcome': 'insufficient'}
    if min(len(tail), len(head)) < 2:
        return result
    left_offsets = [offset for offset, _ in tail]
    right_offsets = [offset for offset, _ in head]
    result['min_correlation'] = min(s for _, s in tail + head)
    spreads = [max(offsets) - min(offsets) for offsets in (left_offsets, right_offsets)]
    result['spread_ms'] = max(spreads)
    if max(spreads) > 120:
        result['outcome'] = 'content_discontinuity'
        return result
    remaining = left['durationMS'] - left['tailStartMS']
    if not 12_000 <= remaining < 12_021:
        raise ValueError('unexpected decoded reference boundary')
    delta = round(median(right_offsets) - median(left_offsets) - remaining)
    result['added_ms'] = delta
    if delta >= 160:
        result['outcome'] = 'gap'
    elif delta <= -160:
        result['outcome'] = 'overlap_or_skip'
    elif abs(delta) >= 80:
        result['outcome'] = 'possible_gap' if delta > 0 else 'possible_overlap_or_skip'
    else:
        result['outcome'] = 'aligned'
    return result
