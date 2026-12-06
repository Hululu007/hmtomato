// Runs inside the rule Worker. The parser builds plain objects and never executes HTML.
function createRuleDOM(currentURL) {
    const { parse, serialize, serializeOuter, adapter, select } = RuleHTMLParser;
    const options = { treeAdapter: adapter };
    const documents = new Map();
    const maxHTML = 2 * 1024 * 1024;
    const block = /^(?:address|article|aside|blockquote|br|dd|div|dl|dt|fieldset|figcaption|figure|footer|form|h[1-6]|header|hr|li|main|nav|ol|p|pre|section|table|td|th|tr|ul)$/;
    const decodeSelector = value => value.replace(/？？/g, "?").replace(/＆＆/g, "&")
        .replace(/；；/g, ";").replace(/，，/g, ",");

    function documentFor(html) {
        if (typeof html !== "string" || !html || html.length > maxHTML) return null;
        if (documents.has(html)) return documents.get(html);
        // Keep table fragments returned by pdfa queryable when passed back to pdfh.
        const tag = html.match(/^\s*<(tr|td|th|thead|tbody|tfoot|caption|colgroup|col)\b/i)?.[1]?.toLowerCase();
        let source = html;
        if (tag === "td" || tag === "th") source = "<tr>" + source + "</tr>";
        if (tag) source = "<table>" + source + "</table>";
        const doc = parse(source, options);
        if (documents.size >= 8) documents.delete(documents.keys().next().value);
        documents.set(html, doc);
        return doc;
    }

    function textFor(node, ownText = false) {
        const parts = [];
        function visit(child) {
            if (child.type === "text") {
                parts.push(child.data);
                return;
            }
            if (ownText || child.type === "script" || child.type === "style") return;
            const separate = block.test(child.name ?? "");
            if (separate) parts.push(" ");
            for (const descendant of child.children ?? []) visit(descendant);
            if (separate) parts.push(" ");
        }
        for (const child of node.children ?? []) visit(child);
        return parts.join("").replace(/\s+/g, " ").trim();
    }

    const selectorOptions = {
        pseudos: {
            "hiker-matches": (node, pattern) => new RegExp(pattern).test(textFor(node)),
            "hiker-matchesown": (node, pattern) => new RegExp(pattern).test(textFor(node, true))
        }
    };

    function query(root, raw) {
        if (!root || !raw) return [];
        const range = raw.match(/^(.*),\s*(-?\d*)\s*:\s*(-?\d*)$/);
        const index = range ? null : raw.match(/^(.*),\s*(-?\d+)$/);
        const css = decodeSelector((range ?? index)?.[1] ?? raw).trim()
            .replace(/:matches(own)?\(/gi, (_, own) => own ? ":hiker-matchesown(" : ":hiker-matches(");
        if (!css) return [];
        try {
            const matches = select(css, [root], selectorOptions);
            if (range) return matches.slice(Number(range[2]), Number(range[3]) || matches.length);
            if (index) {
                const found = matches.at(Number(index[2]));
                return found ? [found] : [];
            }
            return matches;
        } catch {
            return [];
        }
    }

    function first(root, step) {
        for (const alternative of step.split("||")) {
            const node = query(root, alternative.trim())[0];
            if (node) return node;
        }
        return null;
    }

    function parent(html, chain) {
        let node = documentFor(html);
        for (const selector of chain) {
            node = first(node, selector);
            if (!node) break;
        }
        return node;
    }

    function pdfa(html, selector) {
        if (typeof selector !== "string" || !selector.trim() || selector.length > 4096) return [];
        const chain = selector.split("&&");
        const last = chain.pop();
        // CommonParser treats a lone selector as the first matching container.
        const root = parent(html, chain.length ? chain : [last]);
        if (!root) return [];
        const result = [];
        let length = 0;
        for (const alternative of last.split("||")) {
            for (const node of query(root, alternative.trim())) {
                const fragment = serializeOuter(node, options);
                length += fragment.length;
                if (result.length >= 500 || length > maxHTML) return result;
                result.push(fragment);
            }
        }
        return result;
    }

    function extract(html, selector, absolute, base) {
        if (typeof selector !== "string" || !selector.trim() || selector.length > 4096) return "";
        const chain = selector.split("&&");
        const field = chain.pop();
        const node = parent(html, chain);
        if (!node) return "";
        for (const option of field.split("||")) {
            const attr = decodeSelector(option.trim());
            const name = attr.toLowerCase();
            if (name === "text") {
                const value = textFor(node);
                if (value) return value;
            } else if (name === "owntext") {
                const value = textFor(node, true);
                if (value) return value;
            } else if (name === "html" || name === "outerhtml") {
                const value = name === "html" ? serialize(node, options) : serializeOuter(node, options);
                if (value) return value;
            } else if (attr && attr !== "*") {
                const key = attr.replace(/^Attr(?:No|Yes)?/, "").toLowerCase();
                const value = (Object.hasOwn(node.attribs ?? {}, key) ? node.attribs[key] : "").trim();
                if (!value) continue;
                if (!absolute) return value;
                if (attr.startsWith("AttrNo")) {
                    try { return new URL(base).origin + value; } catch { return value; }
                }
                const link = value.match(/\$(https?:\/\/\S+)/i)?.[1] ??
                    value.match(/url\(\s*['"]?(https?:\/\/[^)'"]+)/i)?.[1] ?? value;
                try { return new URL(link, base).href; } catch { return link; }
            }
        }
        return "";
    }

    const pdfh = (html, selector) => extract(html, selector, false);
    const pd = (html, selector, base) => extract(html, selector, true, base || currentURL());
    return { pdfa, pdfh, pd, parseDom: pd, parseDomForArray: pdfa, parseDomForHtml: pdfh };
}
