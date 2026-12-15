// Meta sends a shared reel either as a direct video file or as a link to its
// Instagram page. Only the page link can be embedded, and only by its shortcode.
const REEL_PATH = /^\/(?:[\w.]+\/)?(reels?|p|tv)\/([\w-]+)(?:\/|$)/;
const INSTAGRAM_HOSTS = ['instagram.com', 'www.instagram.com'];

export const getInstagramEmbedUrl = url => {
  let parsed;
  try {
    parsed = new URL(url);
  } catch {
    return null;
  }
  if (parsed.protocol !== 'https:') return null;
  if (!INSTAGRAM_HOSTS.includes(parsed.hostname)) return null;

  const match = parsed.pathname.match(REEL_PATH);
  if (!match) return null;

  const type = match[1] === 'reels' ? 'reel' : match[1];
  return `https://www.instagram.com/${type}/${match[2]}/embed/`;
};
