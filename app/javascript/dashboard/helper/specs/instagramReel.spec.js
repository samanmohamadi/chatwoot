import { getInstagramEmbedUrl } from '../instagramReel';

describe('getInstagramEmbedUrl', () => {
  it.each([
    ['https://www.instagram.com/reel/Dg7pngVo4TB/', 'reel/Dg7pngVo4TB'],
    ['https://instagram.com/reels/DfplG12C-W6?igsh=x', 'reel/DfplG12C-W6'],
    ['https://www.instagram.com/some.user/reel/Abc_1/', 'reel/Abc_1'],
    ['https://www.instagram.com/p/Abc/', 'p/Abc'],
  ])('builds the embed link for %s', (url, path) => {
    expect(getInstagramEmbedUrl(url)).toBe(
      `https://www.instagram.com/${path}/embed/`
    );
  });

  it.each([
    undefined,
    '',
    'not a url',
    'https://lookaside.fbsbx.com/ig_messaging_cdn/?asset_id=1',
    'https://www.instagram.com/some.user/',
    'https://www.instagram.com.evil.com/reel/Abc/',
    'http://www.instagram.com/reel/Abc/',
  ])('returns null for %s', url => {
    expect(getInstagramEmbedUrl(url)).toBeNull();
  });
});
