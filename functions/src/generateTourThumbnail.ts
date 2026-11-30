import * as functions from 'firebase-functions/v1';
import { getFirestore } from 'firebase-admin/firestore';
import { getDownloadURL, getStorage } from 'firebase-admin/storage';
import * as path from 'path';
import * as os from 'os';
import * as fs from 'fs';
import sharp from 'sharp';

/**
 * Extracts the stored filename from a Firebase Storage download URL or plain URL.
 * Example: `.../o/tours%2Ft1%2Fposts%2Fabc.jpg?alt=media` -> `abc.jpg`.
 */
export function extractFileNameFromUrl(url: string): string | null {
  if (!url) return null;
  try {
    const parsed = new URL(url);
    const oIdx = parsed.pathname.indexOf('/o/');
    if (oIdx !== -1) {
      const encodedPath = parsed.pathname.slice(oIdx + 3);
      const decodedPath = decodeURIComponent(encodedPath);
      const base = path.posix.basename(decodedPath);
      return base || null;
    }
    const base = path.posix.basename(parsed.pathname);
    return base || null;
  } catch {
    return null;
  }
}

/**
 * Builds the thumbnail Storage object path for a tour post image.
 * Input: `tours/{tourId}/posts/{fileName}`
 * Output: `tours/{tourId}/posts/thumbs/{fileNameNoExt}_thumb.webp`
 */
export function tourPostThumbPath(tourId: string, fileName: string): string {
  const fileNameNoExt = path.parse(fileName).name;
  return `tours/${tourId}/posts/thumbs/${fileNameNoExt}_thumb.webp`;
}

/**
 * generateTourThumbnail
 *
 * Triggered whenever a file is uploaded to `tours/{tourId}/posts/{fileName}`.
 * - Resizes images to max 480×480 WebP (EXIF-rotated) for fast progressive
 *   first-paint loading in Moments.
 * - Writes the thumbnail to `tours/{tourId}/posts/thumbs/{fileNameNoExt}_thumb.webp`
 *   with `uploadedByEmail` metadata preserved so member/tour purges remove it too.
 * - Uses `getDownloadURL` (token-protected) rather than `makePublic()` to preserve
 *   private tour access.
 * - Updates any matching post in `tours/{tourId}/posts` if it already exists.
 */
export const generateTourThumbnail = functions
  .region('asia-south1')
  .runWith({ memory: '512MB', timeoutSeconds: 60 })
  .storage.object()
  .onFinalize(async (object) => {
    const filePath = object.name;
    const contentType = object.contentType || '';

    if (!filePath) return;
    if (!contentType.startsWith('image/')) return;
    if (filePath.includes('/thumbs/') || filePath.includes('_thumb')) return;

    // Match exact `tours/{tourId}/posts/{fileName}`
    const segments = filePath.split('/');
    if (segments.length !== 4 || segments[0] !== 'tours' || segments[2] !== 'posts') {
      return;
    }
    const tourId = segments[1];
    const fileName = segments[3];
    if (!tourId || !fileName) return;

    const bucket = getStorage().bucket(object.bucket);
    const thumbDestPath = tourPostThumbPath(tourId, fileName);
    const fileNameNoExt = path.parse(fileName).name;
    const tempInputPath = path.join(os.tmpdir(), `tour_in_${fileNameNoExt}`);
    const tempOutputPath = path.join(os.tmpdir(), `tour_thumb_${fileNameNoExt}.webp`);

    try {
      await bucket.file(filePath).download({ destination: tempInputPath });

      await sharp(tempInputPath)
        .rotate()
        .resize(480, 480, { fit: 'inside', withoutEnlargement: true })
        .webp({ quality: 75 })
        .toFile(tempOutputPath);

      const uploadedByEmail =
        typeof object.metadata?.uploadedByEmail === 'string'
          ? object.metadata.uploadedByEmail
          : '';

      await bucket.upload(tempOutputPath, {
        destination: thumbDestPath,
        metadata: {
          contentType: 'image/webp',
          cacheControl: 'public, max-age=31536000',
          metadata: uploadedByEmail ? { uploadedByEmail } : undefined,
        },
      });

      const thumbUrl = await getDownloadURL(bucket.file(thumbDestPath));

      // If the post document was already created, attach the thumbnail URL now.
      const recentPosts = await getFirestore()
        .collection('tours')
        .doc(tourId)
        .collection('posts')
        .orderBy('createdAt', 'desc')
        .limit(25)
        .get();

      for (const doc of recentPosts.docs) {
        const images = doc.data().images;
        if (!Array.isArray(images)) continue;
        const matches = images.some(
          (u) => typeof u === 'string' && extractFileNameFromUrl(u) === fileName,
        );
        if (!matches) continue;

        const existing = (doc.data().thumbnailUrls as Record<string, string> | undefined) ?? {};
        await doc.ref.update({
          thumbnailUrls: { ...existing, [fileName]: thumbUrl },
        });
      }

      console.log(`[generateTourThumbnail] Created ${thumbDestPath}`);
    } catch (err) {
      console.error('[generateTourThumbnail] Error:', err);
    } finally {
      if (fs.existsSync(tempInputPath)) fs.unlinkSync(tempInputPath);
      if (fs.existsSync(tempOutputPath)) fs.unlinkSync(tempOutputPath);
    }
  });

/**
 * attachTourPostThumbnails
 *
 * Triggered when a Moments post is created in `tours/{tourId}/posts/{postId}`.
 * Attaches any already-generated thumbnails from `tours/{tourId}/posts/thumbs/`
 * so there is no race condition when image upload finishes before `addPost`.
 */
export const attachTourPostThumbnails = functions
  .region('asia-south1')
  .firestore.document('tours/{tourId}/posts/{postId}')
  .onCreate(async (snap, context) => {
    const post = snap.data();
    if (!post || !Array.isArray(post.images) || post.images.length === 0) return;

    const { tourId } = context.params;
    const bucket = getStorage().bucket();
    const existing = (post.thumbnailUrls as Record<string, string> | undefined) ?? {};
    const updates: Record<string, string> = { ...existing };
    let changed = false;

    for (const rawUrl of post.images) {
      if (typeof rawUrl !== 'string') continue;
      const fileName = extractFileNameFromUrl(rawUrl);
      if (!fileName || updates[fileName]) continue;

      const thumbFile = bucket.file(tourPostThumbPath(tourId, fileName));
      try {
        const [exists] = await thumbFile.exists();
        if (!exists) continue;
        updates[fileName] = await getDownloadURL(thumbFile);
        changed = true;
      } catch (err) {
        console.warn(`[attachTourPostThumbnails] Could not check thumb for ${fileName}:`, err);
      }
    }

    if (changed) {
      await snap.ref.update({ thumbnailUrls: updates });
    }
  });
