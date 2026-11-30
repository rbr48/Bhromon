import { initializeApp } from 'firebase-admin/app';

initializeApp();

// ── Core scoring & content lifecycle ──────────────────────────────────────────
export { computeExplorerScore } from './computeExplorerScore';

// ── Chat: rate-limiting & media thumbnails ────────────────────────────────────
export { chatRateLimiter } from './chatRateLimiter';
export { generateChatThumbnail } from './generateChatThumbnail';
export {
  generateTourThumbnail,
  attachTourPostThumbnails,
} from './generateTourThumbnail';

// ── Push Notifications & Reminders (Firebase Cloud Functions + Scheduler) ─────
export { sendBroadcastNotification } from './sendBroadcastNotification';
export { sendChannelNotification } from './sendChannelNotification';
export { sendGeneralNotification } from './sendGeneralNotification';
export { sendTourCommentNotification } from './sendTourCommentNotification';
export { sendTourLedgerNotification } from './sendTourLedgerNotification';
export { sendTourNoticeNotification } from './sendTourNoticeNotification';
export { sendTourNoticeReminders } from './sendTourNoticeReminders';
export { sendTourPostNotification } from './sendTourPostNotification';
export { sendTourReactionNotification } from './sendTourReactionNotification';
export { sendTourSosNotification } from './sendTourSosNotification';
export { pingTourNotice } from './pingTourNotice';

// ── Online 29 table (server-run game) ─────────────────────────────────────────
export { card29Start, card29Act, card29Advance, card29Leave } from './card29/callables';

// ── Online Teen Patti table (server-run game) ─────────────────────────────────
export { teenPattiStart, teenPattiAct, teenPattiAdvance, teenPattiLeave } from './teenPatti/callables';

// ── Online carrom board (server-run game) ─────────────────────────────────────
export { carromStart, carromShoot, carromAdvance, carromLeave } from './carrom/callables';

// ── Admin, Maintenance & Compliance ───────────────────────────────────────────
export { promoteToRegionExpert } from './promoteToRegionExpert';
export { gdprDeleteUser } from './gdprDeleteUser';
export {
  onTourMembershipRemoved,
  onTourDeleted,
  retryTourPurgeJobs,
} from './tourContentPurge';
export { retainData } from './retainData';
export { backupFirestore } from './backupFirestore';
export {
  cleanupExpiredStories,
  cleanupJourneyEvents,
} from './scheduledMaintenance';

// ── Auth: OTP generation and verification ─────────────────────────────────────
export { sendOtpEmail } from './sendOtpEmail';
export { verifyOtp } from './verifyOtp';
export { registerWithEmailOtp } from './registerWithEmailOtp';
export { resetPasswordWithOtp } from './resetPasswordWithOtp';
