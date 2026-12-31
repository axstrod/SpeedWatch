// curvecrew.app and www.curvecrew.app send every visitor to the same page on curvecrew.com.
export default {
  fetch(request) {
    const from = new URL(request.url);
    const to = new URL(from.pathname.replace(/^\/+/, '/') + from.search, 'https://curvecrew.com');
    return new Response(null, { status: 301, headers: { Location: to.href, 'Cache-Control': 'max-age=3600' } });
  },
};
