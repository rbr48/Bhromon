import {
  extractFileNameFromUrl,
  tourPostThumbPath,
} from '../generateTourThumbnail';

describe('generateTourThumbnail helpers', () => {
  test('extractFileNameFromUrl parses Firebase Storage download URLs', () => {
    const url =
      'https://firebasestorage.googleapis.com/v0/b/bhromon-ff801.firebasestorage.app/o/tours%2Ftour123%2Fposts%2Fabc123.jpg?alt=media&token=xyz';
    expect(extractFileNameFromUrl(url)).toBe('abc123.jpg');
  });

  test('extractFileNameFromUrl parses standard HTTPS URLs', () => {
    const url = 'https://bhromon.fun/media/tour123/posts/photo.png';
    expect(extractFileNameFromUrl(url)).toBe('photo.png');
  });

  test('extractFileNameFromUrl returns null for empty or invalid strings', () => {
    expect(extractFileNameFromUrl('')).toBeNull();
    expect(extractFileNameFromUrl('not-a-url')).toBeNull();
  });

  test('tourPostThumbPath builds deterministic webp path under posts/thumbs', () => {
    expect(tourPostThumbPath('tour123', 'abc123.jpg')).toBe(
      'tours/tour123/posts/thumbs/abc123_thumb.webp',
    );
  });
});
