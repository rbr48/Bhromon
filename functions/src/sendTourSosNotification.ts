import { Timestamp, getFirestore } from 'firebase-admin/firestore';
import * as functions from 'firebase-functions/v1';
import {
  activeMemberEmails,
  pushTargetsForUids,
  sendPush,
  uidsForEmails,
} from './lib/tourPush';

const SOS_CHANNEL_ID = 'bhromon_sos';
const SOS_PRESETS = new Set(['mess', 'society']);
const SOS_OWN_ALERT_MS = 10 * 60 * 1000;

/** Whether a tour document supports safety alerts (matches firestore.rules `sosAllowedTour`). */
export function sosAllowed(tour: Record<string, unknown> | undefined): boolean {
  if (!tour) return false;
  const preset = tour.preset;
  if (preset === null || preset === undefined || preset === '') return true;
  return typeof preset === 'string' && SOS_PRESETS.has(preset);
}

/**
 * sendTourSosNotification
 *
 * Triggered on every new SOS alert in tours/{tourId}/sos/{alertId}.
 * Sends a high-priority SOS push on the `bhromon_sos` channel to all active
 * members except the sender.
 */
export const sendTourSosNotification = functions
  .region('asia-south1')
  .firestore.document('tours/{tourId}/sos/{alertId}')
  .onCreate(async (snap, context) => {
    const alert = snap.data();
    if (!alert || alert.resolved !== false) return;

    const { tourId, alertId } = context.params;
    const senderEmail = String(alert.senderEmail ?? '').trim().toLowerCase();
    if (!senderEmail) return;

    const createdAt = alert.createdAt as Timestamp | undefined;
    if (createdAt && typeof createdAt.toMillis === 'function') {
      if (Date.now() - createdAt.toMillis() > SOS_OWN_ALERT_MS) return;
    }

    try {
      const db = getFirestore();
      const tourSnap = await db.collection('tours').doc(tourId).get();
      if (!tourSnap.exists || !sosAllowed(tourSnap.data())) return;

      const members = await activeMemberEmails(tourId, senderEmail);
      if (members.length === 0) return;

      const senderName =
        typeof alert.senderName === 'string' && alert.senderName.trim() !== ''
          ? alert.senderName.trim()
          : 'A member';
      const note =
        typeof alert.note === 'string' && alert.note.trim() !== ''
          ? alert.note.trim()
          : 'Needs urgent help! Tap to view location.';
      const sosTag = `sos_${alertId}`;

      const targets = await pushTargetsForUids(await uidsForEmails(members));
      await sendPush(
        targets,
        {
          notification: {
            title: `🚨 SOS Alert from ${senderName}`,
            body: note,
          },
          data: {
            action: 'sos',
            tourId,
            alertId,
          },
          android: {
            priority: 'high',
            collapseKey: sosTag,
            notification: {
              channelId: SOS_CHANNEL_ID,
              tag: sosTag,
            },
          },
          apns: {
            headers: {
              'apns-collapse-id': sosTag,
            },
            payload: {
              aps: {
                sound: 'default',
                'interruption-level': 'time-sensitive',
              },
            },
          },
        },
        `sendTourSosNotification ${alertId}`,
      );
    } catch (e) {
      console.error('[sendTourSosNotification] Failed to send SOS push:', e);
    }
  });
