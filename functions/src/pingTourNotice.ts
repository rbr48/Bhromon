import {
  FieldValue,
  Timestamp,
  Transaction,
  getFirestore,
} from 'firebase-admin/firestore';
import * as functions from 'firebase-functions/v1';
import {
  activeMemberEmails,
  pushTargetsForUids,
  sendPush,
  uidsForEmails,
} from './lib/tourPush';

const TOUR_ID_RE = /^[A-Za-z0-9_-]{1,64}$/;
const NOTICE_ID_RE = /^[A-Za-z0-9_-]{1,128}$/;
const PING_GAP_MS = 30 * 60 * 1000;

export type PingRefusalReason =
  | 'not_found'
  | 'no_answer_needed'
  | 'archived'
  | 'nobody_waiting'
  | 'too_soon';

export function asksAnswer(record: Record<string, unknown>): boolean {
  return record.requireAck === true || record.kind === 'rollcall';
}

export function isArchivedNotice(
  record: Record<string, unknown>,
  nowMs: number,
): boolean {
  const expires = record.expiresAt as Timestamp | undefined;
  if (!expires || typeof expires.toMillis !== 'function') return false;
  return nowMs > expires.toMillis();
}

export function waitingMemberEmails(
  record: Record<string, unknown>,
  members: string[],
): string[] {
  const raw = Array.isArray(record.ackBy) ? record.ackBy : [];
  const answered = new Set(
    raw
      .filter((e): e is string => typeof e === 'string')
      .map((e) => e.trim().toLowerCase()),
  );
  const waiting: string[] = [];
  const seen = new Set<string>();
  for (const m of members) {
    const email = m.trim().toLowerCase();
    if (email && !answered.has(email) && !seen.has(email)) {
      seen.add(email);
      waiting.push(email);
    }
  }
  return waiting;
}

export function ackPingRefusal(
  record: Record<string, unknown>,
  nowMs: number,
  waiting: string[],
): { reason: PingRefusalReason; retryAfter: number } | null {
  if (!asksAnswer(record)) return { reason: 'no_answer_needed', retryAfter: 0 };
  if (isArchivedNotice(record, nowMs)) return { reason: 'archived', retryAfter: 0 };
  if (waiting.length === 0) return { reason: 'nobody_waiting', retryAfter: 0 };
  const last = record.ackPingSentAt as Timestamp | undefined;
  if (last && typeof last.toMillis === 'function') {
    const elapsed = nowMs - last.toMillis();
    if (elapsed < PING_GAP_MS) {
      const retryAfter = Math.max(1, Math.ceil((PING_GAP_MS - elapsed) / 1000));
      return { reason: 'too_soon', retryAfter };
    }
  }
  return null;
}

/**
 * pingTourNotice
 *
 * Lets a group owner or admin send an immediate reminder push to members who
 * have not yet acknowledged a notice, enforcing a 30-minute cooldown per notice.
 */
export const pingTourNotice = functions
  .region('asia-south1')
  .https.onCall(async (data, context) => {
    const callerEmail = context.auth?.token?.email?.trim().toLowerCase();
    if (!context.auth || !callerEmail) {
      throw new functions.https.HttpsError(
        'unauthenticated',
        'Sign in to send a reminder.',
      );
    }

    const tourId = typeof data?.tourId === 'string' ? data.tourId.trim() : '';
    const noticeId = typeof data?.noticeId === 'string' ? data.noticeId.trim() : '';
    if (!TOUR_ID_RE.test(tourId) || !NOTICE_ID_RE.test(noticeId)) {
      throw new functions.https.HttpsError(
        'invalid-argument',
        'Invalid group or notice id.',
      );
    }

    const db = getFirestore();
    const membershipSnap = await db
      .collection('memberships')
      .doc(`${tourId}__${callerEmail}`)
      .get();
    const membership = membershipSnap.data();
    const role = typeof membership?.role === 'string' ? membership.role : '';
    if (
      !membershipSnap.exists ||
      membership?.status !== 'active' ||
      (role !== 'owner' && role !== 'admin')
    ) {
      throw new functions.https.HttpsError(
        'permission-denied',
        'Only the group owner or an admin can send a reminder.',
      );
    }

    const members = await activeMemberEmails(tourId, '');
    const noticeRef = db
      .collection('tours')
      .doc(tourId)
      .collection('notices')
      .doc(noticeId);

    const outcome = await db.runTransaction(async (tx: Transaction) => {
      const snap = await tx.get(noticeRef);
      if (!snap.exists) {
        return {
          status: 'refused' as const,
          reason: 'not_found' as const,
          retryAfter: 0,
        };
      }
      const record = (snap.data() ?? {}) as Record<string, unknown>;
      const waiting = waitingMemberEmails(record, members);
      const refusal = ackPingRefusal(record, Date.now(), waiting);
      if (refusal !== null) {
        return {
          status: 'refused' as const,
          reason: refusal.reason,
          retryAfter: refusal.retryAfter,
        };
      }
      const prevCount =
        typeof record.ackPingCount === 'number' && record.ackPingCount >= 0
          ? Math.floor(record.ackPingCount)
          : 0;
      tx.update(noticeRef, {
        ackPingSentAt: FieldValue.serverTimestamp(),
        ackPingCount: prevCount + 1,
      });
      return {
        status: 'sent' as const,
        record,
        waiting,
      };
    });

    if (outcome.status === 'refused') {
      return outcome;
    }

    const titleRaw = outcome.record.title;
    const noticeTitle =
      typeof titleRaw === 'string' && titleRaw.trim() !== ''
        ? titleRaw.trim()
        : 'Group notice';
    const waitingCount = outcome.waiting.length;
    const body =
      waitingCount === 1
        ? '1 member still needs to reply'
        : `${waitingCount} members still need to reply`;

    const targets = await pushTargetsForUids(await uidsForEmails(outcome.waiting));
    await sendPush(
      targets,
      {
        notification: {
          title: `Reminder: ${noticeTitle}`,
          body,
        },
        data: {
          action: 'notice',
          tourId,
          noticeId,
        },
        android: {
          priority: 'high',
        },
      },
      `pingTourNotice ${noticeId}`,
    );

    return {
      status: 'sent',
      waiting: waitingCount,
      pushes: targets.length,
    };
  });
