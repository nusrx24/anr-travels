export default {
  async fetch(request, env) {
    const response = await env.ASSETS.fetch(request);
    const headers = new Headers(response.headers);
    const pathname = new URL(request.url).pathname;
    const contentType = headers.get('Content-Type') || '';

    headers.set('X-Content-Type-Options', 'nosniff');
    headers.set('Referrer-Policy', 'no-referrer');
    headers.set('X-Frame-Options', 'DENY');
    headers.set('Strict-Transport-Security', 'max-age=31536000');
    headers.set('Permissions-Policy',
      'camera=(), microphone=(), geolocation=()');

    if (/text\/html|javascript|json/i.test(contentType) ||
        /\.(html?|js|json)$/i.test(pathname)) {
      headers.set('Cache-Control', 'no-cache');
    }

    return new Response(response.body, {
      status: response.status,
      statusText: response.statusText,
      headers,
    });
  },
};
