def native_end(track):
    last = track.get('lastMS')
    if last is None:
        return None, None
    for key in ('itemDurationMS', 'endMediaMS'):
        value = track.get(key)
        if value is not None and value > 0 and -150 <= value - last <= 1_100:
            return value, key
    return None, None


def handoff(outgoing, incoming):
    end, source = native_end(outgoing)
    before, after = outgoing.get('lastTickMS'), incoming.get('firstTickMS')
    interval = after - before if before is not None and after is not None else None
    outgoing_anchor, incoming_anchor = outgoing.get('lastAnchorMS'), incoming.get('firstAnchorMS')
    estimate = None
    if end is not None and outgoing_anchor is not None and incoming_anchor is not None:
        estimate = incoming_anchor - outgoing_anchor - end
    if estimate is None or interval is None or interval < 0:
        status = 'inconclusive'
    elif estimate >= 250:
        status = 'clock_delay'
    elif estimate <= -250:
        status = 'clock_overlap'
    elif interval > 350:
        status = 'sampling_gap'
    elif abs(estimate) >= 100:
        status = 'review'
    else:
        status = 'within_poll_resolution'
    lead = outgoing.get('nextReadyMS')
    queued = outgoing.get('nextQueuedMS')
    end_notice, advance_notice = outgoing.get('endTickMS'), incoming.get('advanceTickMS')
    return dict(estimate_ms=estimate, end_time_source=source, tick_interval_ms=interval,
                next_ready_lead_ms=end - lead if end is not None and lead is not None else None,
                next_queued_lead_ms=end - queued if end is not None and queued is not None else None,
                selection_minus_end_notice_ms=advance_notice - end_notice
                if advance_notice is not None and end_notice is not None else None,
                status=status)


def evaluate(report, catalog_ms):
    tracks = report['tracks']
    count = len(tracks)
    issues = []
    if report['stage'] != 'complete' or report['failure'] or not report['checked_queue'] or not report['natural_end']:
        issues.append('incomplete_playback')
    if not 3 <= count <= 7 or count != len(catalog_ms) or report['visited'] != list(range(count)):
        issues.append('track_order')
    if any(report[key] for key in ('commands', 'seeks', 'route_errors')):
        issues.append('external_command_seek_or_output_change')
    drift = []
    for index, (track, catalog_duration) in enumerate(zip(tracks, catalog_ms), 1):
        start, finish = track.get('firstAnchorMS'), track.get('lastAnchorMS')
        clock_drift = finish - start if start is not None and finish is not None else None
        drift.append(clock_drift)
        end, _ = native_end(track)
        duration = end if end is not None else catalog_duration
        observed = track.get('lastMS')
        if track['inserts'] != 1 or track['ends'] != 1:
            issues.append(f'track_{index}_occurrences_or_ends')
        if (track['samples'] < duration // 180 or track.get('firstMS', 1000) >= 1000 or observed is None
                or abs(observed - duration) >= 1100 or abs(observed - catalog_duration) >= 2000):
            issues.append(f'track_{index}_coverage')
        if track['backward'] or track['forward'] or track['maxWaitMS'] >= 500 or clock_drift is None or abs(clock_drift) >= 500:
            issues.append(f'track_{index}_clock_discontinuity')
    boundaries = [handoff(a, b) for a, b in zip(tracks, tracks[1:])]
    for index, boundary in enumerate(boundaries, 1):
        if boundary['status'] != 'within_poll_resolution':
            issues.append(f'handoff_{index}_{boundary["status"]}')
    return dict(issues=issues, boundaries=boundaries, clock_drift_ms=drift, passed=not issues)

