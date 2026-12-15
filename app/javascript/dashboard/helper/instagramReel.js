// Meta sends a shared reel either as a direct video file or as a link to its
// Instagram page. A page link cannot be played as a video, and can only be
// embedded when it carries the reel's shortcode ("/share/..." links do not).
const REEL_PATH = /^\/(?:(?!share\/)[\w.]+\/)?(reels?|p|tv)\/([\w-]+)(?:\/|$)/;
const INSTAGRAM_HOSTS = [
  'instagram.com',
  'www.instagram.com',
  'm.instagram.com',
];

const parseInstagramPage = url => {
  try {
    const parsed = new URL(url);
    const isPage =
      parsed.protocol === 'https:' && INSTAGRAM_HOSTS.includes(parsed.host);
    return isPage ? parsed : null;
  } catch {
    return null;
  }
};

export const isInstagramPageUrl = url => !!parseInstagramPage(url);

export const getInstagramEmbedUrl = url => {
  const match = parseInstagramPage(url)?.pathname.match(REEL_PATH);
  if (!match) return null;

  const type = match[1] === 'reels' ? 'reel' : match[1];
  return `https://www.instagram.com/${type}/${match[2]}/embed/`;
};
