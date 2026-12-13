import Foundation
import WebKit

/// Loads an article's original web page off-screen and extracts the main article text
/// ("reader mode"), so teaser-only feeds can be read in full inside the app.
enum ArticleExtractor {
    /// Feed content with at least this much text is considered a full article already.
    static let fullTextThreshold = 1200
    /// Bump when the extraction heuristics change, so cached results get refreshed.
    static let version = 2
    private static let timeout: Duration = .seconds(20)

    /// Returns the cleaned article HTML, or `nil` if nothing better than the feed text was found.
    static func extract(from url: URL) async -> String? {
        var configuration = WebPage.Configuration()
        // Only the HTML document is needed: no images, scripts, styles or trackers.
        configuration.loadsSubresources = false
        configuration.defaultNavigationPreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let page = WebPage(configuration: configuration)

        let loaded = await withTaskGroup(of: Bool.self) { group in
            group.addTask { @MainActor in
                do {
                    for try await _ in page.load(URLRequest(url: url)) {}
                    return true
                } catch {
                    return false
                }
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        guard loaded else { return nil }

        // Our own script runs even though the page's scripts are disabled.
        guard let html = try? await page.callJavaScript(extractionScript) as? String,
              HTMLText.textLength(html) >= 300 else { return nil }
        return html
    }

    /// Readability-style heuristic: every paragraph adds its text length to its parent
    /// (and half to its grandparent); the best-scoring container is the article body.
    private static let extractionScript = #"""
    const negative = /comment|footer|sidebar|related|share|social|newsletter|teaser|promo|advert|banner|cookie|consent|breadcrumb|meta|tags|author-box|nav/i;
    const scores = new Map();
    const add = (el, value) => {
        if (!el || el === document.body || el === document.documentElement) return;
        const hint = (el.className || '') + ' ' + (el.id || '');
        if (typeof hint === 'string' && negative.test(hint)) value *= 0.2;
        scores.set(el, (scores.get(el) || 0) + value);
    };
    for (const p of document.querySelectorAll('p, pre, blockquote, li')) {
        // Ignore menus and page chrome.
        if (p.closest('nav, header, footer, aside, menu, [role="navigation"], [role="menu"], [role="banner"]')) continue;
        if (p.tagName === 'LI' && p.querySelector('ul, ol, a[href]') && p.querySelectorAll('a').length * 40 > (p.textContent || '').length) continue;
        const length = (p.textContent || '').trim().length;
        if (length < 40) continue;
        const commas = (p.textContent.match(/,/g) || []).length;
        const value = length + commas * 10;
        add(p.parentElement, value);
        add(p.parentElement && p.parentElement.parentElement, value / 2);
    }
    let best = null, bestScore = 0;
    for (const [el, score] of scores) {
        let s = score;
        if (el.matches('article, [itemprop="articleBody"], main')) s *= 1.25;
        if (s > bestScore) { bestScore = s; best = el; }
    }
    if (!best) return null;
    // Prefer an enclosing <article> if the best block is just one part of it.
    const article = best.closest('article, [itemprop="articleBody"]');
    if (article && (article.textContent || '').length < (best.textContent || '').length * 3) best = article;

    const root = best.cloneNode(true);
    const text = el => (el.textContent || '').replace(/\s+/g, ' ').trim();

    // 1. Structural junk.
    root.querySelectorAll('script, style, noscript, iframe, form, button, input, select, textarea, nav, aside, footer, header, svg, video, audio, time, menu, dialog, [role="navigation"], [role="complementary"], [role="banner"], [role="toolbar"], [aria-hidden="true"], [hidden]')
        .forEach(el => el.remove());
    root.querySelectorAll('*').forEach(el => {
        const hint = (typeof el.className === 'string' ? el.className : '') + ' ' + (el.id || '');
        if (/byline|author|dateline|kicker|toolbar|actions|print|readaloud|audio|toc|table-of-contents|inhaltsverzeichnis|paywall|ad-|-ad\b|anzeige|werbung|credit|copyright|rating|survey|recommend/i.test(hint)
            && text(el).length < 400) el.remove();
        else if (negative.test(hint) && text(el).length < 600) el.remove();
    });

    // 2. Boilerplate phrases that sites put between paragraphs.
    const boilerplate = /^(weiterlesen nach der anzeige|anzeige|werbung|advertisement|vorlesen|druckansicht|vorlesen druckansicht|drucken|teilen|artikel teilen|merken|inhaltsverzeichnis|von|mehr zum thema|mehr anzeigen|zum artikel|kommentare?( lesen| anzeigen)?|\d+ kommentare?|lesezeit:? ?\d+ ?min\.?|\d{1,2}:\d{2}( uhr)?|stand: .*|audio( anhören)?|video( ansehen)?|jetzt abonnieren.*|newsletter.*|share|print|listen|read more|related( articles)?)$/i;
    const credit = /^\(?(bild|foto|grafik|quelle|image|photo|illustration)( ?\/ ?\w+)?\s*:/i;
    for (const el of Array.from(root.querySelectorAll('*'))) {
        if (!el.isConnected || el.querySelector('img')) continue;
        const t = text(el);
        if (t.length < 80 && (boilerplate.test(t) || credit.test(t))) el.remove();
    }

    // 3. Link-heavy lists and blocks (author lists, related links, tag clouds).
    for (const el of Array.from(root.querySelectorAll('ul, ol, div, section'))) {
        if (!el.isConnected || el.querySelector('img')) continue;
        const t = text(el).length;
        if (t === 0) continue;
        const linkText = Array.from(el.querySelectorAll('a')).reduce((n, a) => n + text(a).length, 0);
        if (linkText / t > 0.6 && t < 600) el.remove();
    }

    // 4. Short scraps before the first real paragraph (kickers, dates, "Von", reading time).
    const blocks = Array.from(root.querySelectorAll('p, div, span, ul, ol, li, h2, h3, h4, h5, h6, strong, small'));
    for (const el of blocks) {
        if (!el.isConnected) continue;
        if (el.tagName === 'P' && text(el).length >= 80) break;
        if (el.querySelector('img, p')) continue;
        if (text(el).length < 80) el.remove();
    }

    // 5. Images: make lazy ones visible, URLs absolute, drop tracking pixels.
    root.querySelectorAll('img').forEach(img => {
        const lazy = img.getAttribute('data-src') || img.getAttribute('data-original') || img.getAttribute('data-lazy-src');
        if (lazy) img.setAttribute('src', lazy);
        const src = img.getAttribute('src');
        if (!src || src.startsWith('data:') || /pixel|tracking|spacer|1x1/i.test(src)) { img.remove(); return; }
        img.setAttribute('src', new URL(src, document.baseURI).href);
        for (const attr of ['srcset', 'sizes', 'loading', 'width', 'height', 'style']) img.removeAttribute(attr);
    });
    root.querySelectorAll('picture source').forEach(s => s.remove());
    root.querySelectorAll('a[href]').forEach(a => a.setAttribute('href', new URL(a.getAttribute('href'), document.baseURI).href));

    // 6. Strip presentation and empty leftovers.
    root.querySelectorAll('*').forEach(el => {
        for (const attr of Array.from(el.attributes)) {
            if (!['href', 'src', 'alt', 'title', 'colspan', 'rowspan'].includes(attr.name)) el.removeAttribute(attr.name);
        }
    });
    let removed = true;
    while (removed) {
        removed = false;
        root.querySelectorAll('div, span, p, section, figure, li, ul, ol, strong, em, a').forEach(el => {
            if (!el.querySelector('img, br, hr, pre, table') && text(el).length === 0) { el.remove(); removed = true; }
        });
    }
    // Drop the duplicate headline – the reader shows its own title.
    root.querySelectorAll('h1').forEach(h => h.remove());
    return root.innerHTML;
    """#
}
