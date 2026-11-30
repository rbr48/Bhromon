import { Timestamp, getFirestore } from 'firebase-admin/firestore';
import * as functions from 'firebase-functions/v1';
import { drainQuery } from './lib/batching';

const MAX_PAGES = 25;
const STORY_LIFETIME_SECONDS = 24 * 3600;
const JOURNEY_EVENT_RETENTION_SECONDS = 30 * 24 * 3600;

export async function runStoryCleanup(nowSeconds = Timestamp.now().seconds) {
  const db = getFirestore();
  const cutoff = new Timestamp(nowSeconds - STORY_LIFETIME_SECONDS, 0);
  return drainQuery(
    db.collectionGroup('stories').where('createdAt', '<', cutoff),
    async (docs) => {
      const batch = db.batch();
      docs.forEach((doc) => batch.delete(doc.ref));
      await batch.commit();
    },
    { maxPages: MAX_PAGES, pageSize: 200 },
  );
}

export async function runJourneyEventCleanup(
  nowSeconds = Timestamp.now().seconds,
) {
  const db = getFirestore();
  const cutoff = new Timestamp(nowSeconds - JOURNEY_EVENT_RETENTION_SECONDS, 0);
  return drainQuery(
    db.collectionGroup('journey_events').where('createdAt', '<', cutoff),
    async (docs) => {
      const batch = db.batch();
      docs.forEach((doc) => batch.delete(doc.ref));
      await batch.commit();
    },
    { maxPages: MAX_PAGES, pageSize: 200 },
  );
}

/** Daily 04:00 Asia/Dhaka — deletes stories older than 24 hours. */
export const cleanupExpiredStories = functions
  .region('asia-south1')
  .pubsub.schedule('0 4 * * *')
  .timeZone('Asia/Dhaka')
  .onRun(async () => {
    const res = await runStoryCleanup();
    console.log(`[cleanupExpiredStories] Deleted ${res.handled} expired stories`);
  });

/** Daily 03:00 Asia/Dhaka — deletes journey_events older than 30 days. */
export const cleanupJourneyEvents = functions
  .region('asia-south1')
  .pubsub.schedule('0 3 * * *')
  .timeZone('Asia/Dhaka')
  .onRun(async () => {
    const res = await runJourneyEventCleanup();
    console.log(`[cleanupJourneyEvents] Deleted ${res.handled} old journey events`);
  });
