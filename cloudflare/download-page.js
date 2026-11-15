// The one piece of code this Worker runs: serving the installation file from ITS OWN address.
//
// Why it exists: the APK is 82 MB and Cloudflare's per-file limit for static assets is 25 MiB, so
// it cannot simply sit in `download-page/`. It is published elsewhere, and without this route a
// shop tapping Download would see that other address — its owner's account name, and a repository
// anyone could browse — in the phone's URL bar and download list.
//
// With this route the shop downloads from this domain and nothing else is visible.
//
// It costs nothing to run: Cloudflare serves a static asset whenever one matches, so this script
// is reached only for paths no asset matched — i.e. only for the single path below. The page
// itself stays as cheap and fast as an assets-only Worker.
//
// THE FILE'S HOME MUST NOT DEPEND ON THE REPOSITORY BEING PUBLIC — and it did. The route fetched
// the release asset anonymously, so the day the repository went private every download answered
// 503 while the release, the asset and the address were all perfectly intact: GitHub answers 404
// to anonymous requests for a private repository's assets, and hides even their existence. The
// ladder below therefore tries each way this file can be reached, and checks rather than assumes.
export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (url.pathname === '/app-release.apk') {
      return serveApk(request, env);
    }

    // Everything else: the static assets, exactly as before.
    return env.ASSETS.fetch(request);
  },
};

/// The release asset's API address, derived from `APK_REPO` + `APK_RELEASE_TAG`.
///
/// Two requests instead of one, and worth it: an asset's numeric id changes with every upload, so a
/// value typed into the configuration would be stale by the next release — while a tag is one word,
/// and is already the thing a release changes here.
async function findAssetApi(env) {
  if (!env.APK_TOKEN || !env.APK_REPO || !env.APK_RELEASE_TAG) return null;
  const url = `https://api.github.com/repos/${env.APK_REPO}/releases/tags/${env.APK_RELEASE_TAG}`;
  const response = await fetch(url, {
    headers: {
      authorization: `Bearer ${env.APK_TOKEN}`,
      accept: 'application/vnd.github+json',
      'user-agent': 'drink-quick-cal-download', // GitHub refuses a request without one.
    },
    cache: 'no-store',
  });
  if (!response.ok) {
    console.log(`release lookup: ${response.status} ${response.statusText}`);
    return null;
  }
  const release = await response.json();
  const asset = (release.assets || []).find((a) => a.name === 'app-release.apk');
  if (!asset) {
    console.log(`release ${env.APK_RELEASE_TAG}: no app-release.apk asset`);
    return null;
  }
  return asset.url;
}

/// Opens the installation file, wherever it currently lives; null when every way failed.
async function openUpstream(env) {
  // 1. R2, when a bucket is bound — no third party, no credential, no rate limit, and correct
  //    whatever the repository's visibility happens to be. Skipped silently while none is bound.
  if (env.APK_BUCKET) {
    const object = await env.APK_BUCKET.get(env.APK_KEY || 'app-release.apk');
    if (object) return { body: object.body, size: object.size };
    console.log('R2: object not found');
  }

  // 2. The release asset through GitHub's API, authenticated — the path that lets a PRIVATE
  //    repository keep serving the file. It must be the API address and not the release's own web
  //    URL: that one answers 404 for a private repository even with a token sent, while
  //    /releases/assets/<id> with `Accept: application/octet-stream` streams the bytes.
  const assetApi = await findAssetApi(env);
  if (assetApi) {
    const authed = await fetch(assetApi, {
      headers: {
        authorization: `Bearer ${env.APK_TOKEN}`,
        accept: 'application/octet-stream',
        'user-agent': 'drink-quick-cal-download',
      },
      // Never let a failure be remembered: a cached 404 outlives the problem that caused it, which
      // is how a route can stay broken long after the thing that broke it is fixed.
      cache: 'no-store',
    });
    if (authed.ok) {
      return { body: authed.body, size: authed.headers.get('content-length') };
    }
    console.log(`github asset: ${authed.status} ${authed.statusText}`);
  }

  // 3. The plain address — what this route did originally, and still right while the file sits
  //    somewhere publicly readable.
  if (env.APK_UPSTREAM) {
    // Asked for as a GET even when the caller sent a HEAD: not every far end answers HEAD, and a
    // HEAD here must not read as an outage. The caller drops the body for a HEAD.
    const upstream = await fetch(env.APK_UPSTREAM, { method: 'GET', cache: 'no-store' });
    if (upstream.ok) {
      return { body: upstream.body, size: upstream.headers.get('content-length') };
    }
    console.log(`upstream: ${upstream.status} ${upstream.statusText}`);
  }

  return null;
}

async function serveApk(request, env) {
  const opened = await openUpstream(env);

  if (!opened) {
    // Unreachable from here. Send the shop back to the page instead of to a wall of plain text: the
    // page owns the wording, in both languages, and carries the retry.
    const back = new URL('/', request.url);
    back.searchParams.set('download', 'unavailable');
    return Response.redirect(back.toString(), 302);
  }

  // Streamed, not buffered: the body is piped straight through, so 82 MB never sits in the
  // Worker's memory and its CPU time stays at zero. A Worker still streaming stays alive, which is
  // why a large file is fine here.
  const headers = new Headers({
    'content-type': 'application/vnd.android.package-archive',
    'content-disposition': 'attachment; filename="app-release.apk"',
  });
  if (opened.size) headers.set('content-length', String(opened.size));

  return new Response(request.method === 'HEAD' ? null : opened.body, {
    status: 200,
    headers,
  });
}
