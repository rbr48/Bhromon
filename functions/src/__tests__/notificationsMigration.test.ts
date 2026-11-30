import { Timestamp } from 'firebase-admin/firestore';
import {
  ackPingRefusal,
  asksAnswer,
  isArchivedNotice,
  waitingMemberEmails,
} from '../pingTourNotice';
import { sosAllowed } from '../sendTourSosNotification';

describe('sosAllowed', () => {
  it('allows trips, households (empty/null preset), mess, and society', () => {
    expect(sosAllowed({})).toBe(true);
    expect(sosAllowed({ preset: null })).toBe(true);
    expect(sosAllowed({ preset: '' })).toBe(true);
    expect(sosAllowed({ preset: 'mess' })).toBe(true);
    expect(sosAllowed({ preset: 'society' })).toBe(true);
  });

  it('denies non-SOS presets and missing tour', () => {
    expect(sosAllowed(undefined)).toBe(false);
    expect(sosAllowed({ preset: 'office' })).toBe(false);
    expect(sosAllowed({ preset: 'study' })).toBe(false);
    expect(sosAllowed({ preset: 'campus' })).toBe(false);
  });
});

describe('pingTourNotice helpers', () => {
  it('detects notices that ask for an answer', () => {
    expect(asksAnswer({ requireAck: true })).toBe(true);
    expect(asksAnswer({ kind: 'rollcall' })).toBe(true);
    expect(asksAnswer({ requireAck: false, kind: 'general' })).toBe(false);
  });

  it('computes waiting members case-insensitively without duplicates', () => {
    const waiting = waitingMemberEmails(
      { ackBy: ['Alice@example.com'] },
      ['alice@example.com', 'bob@example.com', 'Bob@example.com', 'carol@example.com'],
    );
    expect(waiting).toEqual(['bob@example.com', 'carol@example.com']);
  });

  it('enforces 30-minute cooldown and archived/nobody_waiting refusals', () => {
    const now = 1_700_000_000_000;
    expect(
      ackPingRefusal({ requireAck: false }, now, ['a@b.com']),
    ).toEqual({ reason: 'no_answer_needed', retryAfter: 0 });

    expect(
      ackPingRefusal(
        { requireAck: true, expiresAt: Timestamp.fromMillis(now - 1000) },
        now,
        ['a@b.com'],
      ),
    ).toEqual({ reason: 'archived', retryAfter: 0 });
    expect(isArchivedNotice({ expiresAt: Timestamp.fromMillis(now - 1) }, now)).toBe(true);

    expect(
      ackPingRefusal({ requireAck: true }, now, []),
    ).toEqual({ reason: 'nobody_waiting', retryAfter: 0 });

    expect(
      ackPingRefusal(
        {
          requireAck: true,
          ackPingSentAt: Timestamp.fromMillis(now - 20 * 60 * 1000),
        },
        now,
        ['a@b.com'],
      ),
    ).toEqual({ reason: 'too_soon', retryAfter: 600 });

    expect(
      ackPingRefusal(
        {
          requireAck: true,
          ackPingSentAt: Timestamp.fromMillis(now - 31 * 60 * 1000),
        },
        now,
        ['a@b.com'],
      ),
    ).toBeNull();
  });
});
