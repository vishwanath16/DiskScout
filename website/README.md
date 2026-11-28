# DiskScout website

A single static page: `index.html`, `style.css`, `main.js`. There's no framework, no build tools, and no third-party scripts, fonts, cookies or analytics.

- **Live site:** https://vishwanath16.github.io/DiskScout/
- **Short address:** https://diskscout.duckdns.org redirects there (see below).

## Preview locally

```sh
scripts/build-website.sh --serve    # then open http://localhost:8000
```

`build-website.sh` assembles `build/site/` from:

- this folder (except this README);
- `docs/icon.png` and `docs/screenshots/*.png`;
- the version number, which it takes from `MARKETING_VERSION` in `project.yml` and puts in place of `{{VERSION}}`.

## Screenshots

The page shows six screenshots and uses the same files as the main README. Put them in `docs/screenshots/`:

| File | Screen |
|---|---|
| `home.png` | Home |
| `analyzer.png` | Analyzer → Overview |
| `storage-map.png` | Analyzer → Map |
| `new-files.png` | New Files |
| `duplicates.png` | Duplicates |
| `junk.png` | Junk |

Notes:

- The frame is 1180 × 760. Larger window screenshots at that aspect ratio look sharpest, for example a 2360 × 1520 Retina capture.
- Until a file exists, the page shows a "coming soon" placeholder in its place.
- The screenshots are public, so they're taken on a demo drive of fake files (`scripts/make-demo-volume.sh`). [docs/screenshots/README.md](../docs/screenshots/README.md) has the step-by-step instructions.

## Download button

The button links to `https://github.com/vishwanath16/DiskScout/releases/latest/download/DiskScout.dmg`.

- That link works once a **published, non-prerelease** GitHub release has an asset named exactly `DiskScout.dmg`. `scripts/make-dmg.sh` writes that file to `dist/`.
- Before the download starts, a dialog offers an optional "Buy me a coffee" link (buymeacoffee.com/vishwanath). Both buttons download the same file.
- Without JavaScript, the button is a plain download link.

## Publishing (GitHub Pages)

The workflow `.github/workflows/pages.yml` builds and deploys the site on every push to `main` that touches the site, the icon, the screenshots or the version. You can also run it by hand from the Actions tab.

One-time setup on GitHub:

1. The repository must be **public**. Pages for private repos needs a paid plan.
2. Go to **Settings → Pages → Build and deployment → Source** and choose **GitHub Actions**.

No custom domain is set in GitHub's Pages settings. The site's own address stays `vishwanath16.github.io/DiskScout`.

## diskscout.duckdns.org → GitHub Pages (Caddy on the Oracle server)

DuckDNS can only point a name at an IP address, not at another name, so the short address is a redirect served by Caddy.

1. **DuckDNS:** at duckdns.org, set `diskscout` to the Oracle instance's public IP. Reserve that IP in Oracle Cloud so it never changes.
2. **Firewall:** ports 80 and 443 must be open in two places:
   - the VCN **security list** (or network security group);
   - the instance's own firewall. On Oracle's Ubuntu images that's iptables. Insert ACCEPT rules for 80 and 443 *above* the REJECT rule, then save them with `netfilter-persistent save`.
3. **Caddy:** add this site block to the Caddyfile and reload Caddy. It gets and renews the HTTPS certificate for the DuckDNS name automatically.

   ```caddy
   diskscout.duckdns.org {
       redir https://vishwanath16.github.io/DiskScout{uri} 302
   }
   ```

   - If Caddy runs in Docker, publish ports 80 and 443 (plus `443/udp` for HTTP/3) on the container. Reload with `docker exec <container> caddy reload --config /etc/caddy/Caddyfile`.
   - The redirect is a 302, so browsers don't cache it forever. That leaves you free to host the site on the server later.

Check it with:

```sh
curl -sI https://diskscout.duckdns.org/ | grep -i '^location'
# location: https://vishwanath16.github.io/DiskScout/
```
