/* dokgen.js --- the behaviour of an API chapter.
 *
 * SPDX-License-Identifier: MIT
 * Copyright © Josep Bigorra <jjbigorra@gmail.com>
 *
 * dokgen writes this file beside the Texinfo chapter it generates.  It
 * adds, on top of what texi2any emits, the few things that make a page of
 * reference documentation pleasant to read: one index holding the sections
 * and every definition, a filter over it, a bar with the theme and, on a
 * phone, the button that opens the index as a drawer.  It also folds the
 * body's own table of contents away, because the index already is one,
 * opens the source a definition carries in a panel of coloured code, reads
 * a module's overview as the outline of its names, copies a signature, an
 * example or a panel of source, and draws a diagram the build left as
 * source from the bundled renderer.  Every drawing, that one and the
 * image a build drew, is moved in a stage of its own, where the reader
 * zooms and drags it; a graph also offers a chip per kind of arrow and
 * lights the node under the pointer together with the arrows it touches.
 *
 * Everything is progressive: the page is complete without this file, and
 * every feature is one selector away from disappearing if the HTML it
 * looks for is not there.  No network and no global of its own: the
 * renderer is a local file, loaded only when a page needs it.
 */

/* --- the shapes this file is written in ------------------------------ */

/* A diagram the build left as source: the example it sits in, and the
   plate the renderer drew it into. */
interface Diagram {
    pre: HTMLPreElement;
    /* The block that holds the source and the button that copies it: it is
       what is hidden once the diagram is drawn, so neither is left over. */
    block: HTMLElement | null;
    /* The image the build drew of the same diagram, in the plate the page
       moved it into: the page hides it and draws its own, and keeps it for
       the reader whose browser runs no script. */
    fallback: HTMLElement | null;
    source: string;
    box: HTMLDivElement | null;
}

/* The bundled renderer, as much of it as this file uses. */
interface MermaidApi {
    initialize(config: Record<string, unknown>): void;
    run(options: { nodes: Element[] }): Promise<void>;
}

interface Window {
    mermaid?: MermaidApi;
}

/* One row of the index: a heading or a page of a split manual, and the
   names under it. */
interface IndexGroup {
    li: HTMLLIElement;
    row: HTMLDivElement;
    link: HTMLAnchorElement;
    target: Element | null;
    label: string;
    entries: IndexEntry[];
    list: HTMLUListElement | null;
    toggle: HTMLButtonElement | null;
    parent: IndexGroup | null;
    depth: number;
}

/* One definition in the index, and the card it names. */
interface IndexEntry {
    li: HTMLLIElement;
    link: HTMLAnchorElement;
    block: Element;
    anchor: Element;
    group: IndexGroup | null;
    text: string;
}

/* A diagram on the page, with the node the reader has chosen. */
interface DiagramView {
    selected: string | null;
    svg: SVGSVGElement;
    clear(): void;
}

/* The stage a drawing is moved in. */
interface Stage {
    dragged: boolean;
    stage: HTMLDivElement;
    group: HTMLDivElement;
}

/* The manual's index, as the build writes it beside the chapter. */
interface ManualEntry {
    kind: string;
    node: string;
    label: string;
    anchor?: string;
    category?: string;
}

interface ManualIndex {
    entries: ManualEntry[];
    repository?: string;
}

/* The index the script builds for the page, and what the rest of the page
   asks of it. */
interface Index {
    nav: HTMLElement;
    filter: HTMLInputElement;
    close: HTMLButtonElement;
    groups: IndexGroup[];
    entries: IndexEntry[];
    remeasure(): void;
}

/* The bar above the page: the button that opens the index on a phone, the
   theme, and the way back to the top. */
interface Chrome {
    bar: HTMLElement;
    menu: HTMLButtonElement;
    theme: HTMLButtonElement;
    top: HTMLButtonElement;
}

(function () {
    "use strict";

    var THEME_KEY = "dokgen-theme";
    /* What marks a stored theme as one the reader picked, rather than the
       one the page happened to open on. */
    var CHOSEN = ":chosen";
    var root = document.documentElement;
    var body = document.body;
    var phone = window.matchMedia("(max-width: 1024px)");

    /* The one loop in this file: a node list, an array and a collection of
       children are walked the same way. */
    function each<T>(list: ArrayLike<T>, fn: (item: T, index: number) => void): void {
        Array.prototype.forEach.call(list, fn);
    }

    /* The definition cards, under the class texi2any gives them and, on a
       build that gives them none, under the category every definition
       carries: the page is the same page, and the index, the signatures
       and the source panels do not disappear with a class name. */
    var definitionCache: ArrayLike<Element> | null = null;

    function definitions(): ArrayLike<Element> {
        if (definitionCache) {
            return definitionCache;
        }
        var found: ArrayLike<Element> = document.querySelectorAll("dl.def-block");
        if (!found.length) {
            var list: Element[] = [];
            each(document.querySelectorAll("dl > dt .category-def"), function (category) {
                var block = category.closest("dl");
                if (block && list.indexOf(block) === -1) {
                    list.push(block);
                }
            });
            each(list, function (block) {
                block.classList.add("def-block");
                each(block.children, function (child) {
                    if (child.tagName === "DT") {
                        child.classList.add("def-line");
                    }
                });
            });
            found = list;
        }
        definitionCache = found;
        return found;
    }

    function tidy(text: string | null): string {
        return (text || "")
            .replace(/\s+/g, " ")
            .replace(/\s*¶+$/, "")
            .replace(/^\d+(\.\d+)*\s+/, "")
            .trim();
    }

    function signatureOf(block: Element): string {
        var line = block.querySelector(":scope > dt");
        if (!line) {
            return "";
        }
        var name = line.querySelector(".def-name");
        var args = line.querySelector(".def-var-arguments");
        var text = (name ? name.textContent : line.textContent) || "";
        if (args && args.textContent.trim()) {
            text += " " + args.textContent.trim();
        }
        return text.replace(/\s+/g, " ").trim();
    }

    function nameOf(block: Element): string {
        var name = block.querySelector(":scope > dt .def-name");
        return name ? name.textContent.trim() : "";
    }

    function kindOf(block: Element): string {
        var kind = block.querySelector(".category-def");
        return kind ? kind.textContent.replace(/[:\s]+$/, "").trim() : "";
    }

    function summaryOf(block: Element): string {
        var statement = block.querySelector(":scope > dd");
        var first = statement && statement.querySelector("p");
        return first ? first.textContent.replace(/\s+/g, " ").trim() : "";
    }

    function reduceMotion(): boolean {
        return window.matchMedia("(prefers-reduced-motion: reduce)").matches;
    }

    /* --- the theme ---------------------------------------------------- */

    /* A theme is the reader's only once they have said so.  Until then the
       page starts on whatever the system reports and follows it while it
       is open; the button is what turns a choice into a remembered one. */

    function forgetTheme(): void {
        try {
            window.localStorage.removeItem(THEME_KEY);
        } catch (error) {
            /* A reader with storage turned off has nothing to forget. */
        }
    }

    function savedTheme(): string | null {
        var value: string | null = null;
        try {
            value = window.localStorage.getItem(THEME_KEY);
        } catch (error) {
            value = null;
        }
        if (!value) {
            return null;
        }
        if (value.slice(-CHOSEN.length) !== CHOSEN) {
            /* Written by a version that remembered the theme it started
               on, which is not a choice the reader made. */
            forgetTheme();
            return null;
        }
        var theme = value.slice(0, -CHOSEN.length);
        return theme === "light" || theme === "dark" ? theme : null;
    }

    function systemTheme(): string {
        return window.matchMedia("(prefers-color-scheme: dark)").matches
            ? "dark"
            : "light";
    }

    function currentTheme(): string {
        return root.getAttribute("data-dk-theme") === "dark" ? "dark" : "light";
    }

    function applyTheme(theme: string, chosen: boolean): void {
        root.setAttribute("data-dk-theme", theme);
        if (!chosen) {
            return;
        }
        try {
            window.localStorage.setItem(THEME_KEY, theme + CHOSEN);
        } catch (error) {
            /* A reader with storage turned off gets the theme for the visit. */
        }
    }

    /* The system can change while the page is open -- a laptop that dims
       itself at night -- so the page listens and follows, unless the
       reader has picked a theme of their own.  A new theme is a new
       palette, so the diagrams are drawn again with it. */
    function followSystemTheme(): void {
        var scheme = window.matchMedia("(prefers-color-scheme: dark)");
        var follow = function (event: MediaQueryListEvent): void {
            if (savedTheme()) {
                return;
            }
            applyTheme(event.matches ? "dark" : "light", false);
            redrawDiagrams();
        };
        if (scheme.addEventListener) {
            scheme.addEventListener("change", follow);
        } else if (scheme.addListener) {
            scheme.addListener(follow);
        }
    }

    /* --- copied text -------------------------------------------------- */

    /* One button says what it did and then says it again, whether it
       copied a signature, an example or the source of a definition. */

    function flash(button: HTMLButtonElement, said: string): void {
        var label = button.getAttribute("data-dk-label") || button.textContent;
        button.setAttribute("data-dk-label", label);
        button.textContent = said;
        button.setAttribute("data-dk-copied", "yes");
        window.setTimeout(function () {
            button.textContent = label;
            button.removeAttribute("data-dk-copied");
        }, 1400);
    }

    function copyText(text: string, button: HTMLButtonElement): void {
        var wrote = navigator.clipboard && navigator.clipboard.writeText(text);
        if (!wrote || !wrote.then) {
            flash(button, "copy failed");
            return;
        }
        wrote.then(function () {
            flash(button, "copied");
        })["catch"](function () {
            flash(button, "copy failed");
        });
    }

    function copyButton(description: string, text: string): HTMLButtonElement {
        var button = document.createElement("button");
        button.type = "button";
        button.className = "dk-code-copy";
        button.textContent = "copy";
        button.title = description;
        button.setAttribute("aria-label", description);
        button.addEventListener("click", function () {
            copyText(text, button);
        });
        return button;
    }

    /* --- pointing at one definition ----------------------------------- */

    /* An anchor is already stable, built from the module and the name; what
       was missing is the gesture that puts one definition in an issue, a
       chat or a commit message. */
    function addPermalink(block: Element, anchor: Element): void {
        var line = block.querySelector(":scope > dt");
        if (!line || !anchor.id) {
            return;
        }
        var button = document.createElement("button");
        button.type = "button";
        button.className = "dk-permalink";
        button.textContent = "#";
        button.title = "Copy the address of this definition";
        button.setAttribute("aria-label", "Copy the address of this definition");
        button.addEventListener("click", function () {
            copyText(window.location.href.split("#")[0] + "#" + anchor.id, button);
        });
        line.appendChild(button);
    }

    /* --- copyable signatures ------------------------------------------ */

    function addCopyButtons(): void {
        each(definitions(), function (block) {
            var line = block.querySelector(":scope > dt");
            var signature = signatureOf(block);
            if (!line || !signature) {
                return;
            }
            var button = document.createElement("button");
            button.type = "button";
            button.className = "dk-copy";
            button.textContent = "copy";
            button.title = "Copy " + signature;
            button.setAttribute("aria-label", "Copy the signature of " + signature);
            button.addEventListener("click", function () {
                copyText(signature, button);
            });
            line.appendChild(button);
        });
    }

    /* --- the source of a definition ----------------------------------- */

    /* A definition's source is an example the chapter marks with an
       anchor.  texi2any writes the underscore of an anchor's name as an
       escape, so the marker's own id carries it. */
    var SOURCE_MARK = "dk_005fsource_005f";

    /* The words a reader looks for first: what a form does, not what it is
       called. */
    var SPECIAL = ("define define* define-public define*-public "
        + "define-module define-syntax define-syntax-rule "
        + "define-record-type lambda let let* letrec letrec* let-values "
        + "if cond case else when unless and or begin do quote quasiquote "
        + "unquote set! delay force parameterize guard dynamic-wind").split(" ");

    var TOKEN = /(;[^\n]*)|(#\|[\s\S]*?\|#)|("(?:[^"\\]|\\.)*")|(#[tf](?=[\s()\[\]"';]|$))|(#\\(?:[a-zA-Z0-9]+|.))|(#[^\s()\[\]"';]+)|([()\[\]])|(-?\d+(?:\.\d+)?)|([^\s()\[\]"';]+)|([\s\S])/g;

    function escapeHtml(text: string): string {
        return text.replace(/&/g, "&amp;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;");
    }

    function isSpecial(word: string): boolean {
        return SPECIAL.indexOf(word) !== -1;
    }

    /* Colour one form: a comment, a string, a character, a number and a
       word are told apart by one expression, which is enough for a page
       that shows code and never runs it.  Every token is escaped, so the
       result is safe to put back as markup. */
    function colourise(text: string): string {
        return text.replace(TOKEN, function (whole, comment, block, string, bool, char, keyword, bracket, number, word) {
            var kind = "";
            if (comment || block) {
                kind = "comment";
            } else if (string) {
                kind = "string";
            } else if (bool || char) {
                kind = "constant";
            } else if (keyword) {
                kind = "keyword";
            } else if (bracket) {
                kind = "paren";
            } else if (number) {
                kind = "number";
            } else if (word && isSpecial(word)) {
                kind = "special";
            }
            var safe = escapeHtml(whole);
            if (!kind) {
                return safe;
            }
            return '<span class="dk-tok-' + kind + '">' + safe + '</span>';
        });
    }

    /* The marker and the example it guards become one panel: the example
       moves inside a details element, which a reader opens and closes
       without this script.  The source is coloured the first time the
       panel is opened, because colouring a page's worth of forms nobody
       has opened costs more nodes and more time than the page can spare. */
    function addSourcePanels(): void {
        var markers = document.querySelectorAll("a[id^='" + SOURCE_MARK + "']");
        each(markers, function (marker) {
            var block = marker.nextElementSibling;
            if (!block) {
                return;
            }
            var pre = block.querySelector("pre");
            if (!pre) {
                return;
            }
            var source = pre;
            var panel = document.createElement("details");
            panel.className = "dk-source";
            var summary = document.createElement("summary");
            summary.textContent = "Source";
            panel.appendChild(summary);
            panel.appendChild(copyButton("Copy the source of this definition",
                                         source.textContent || ""));
            /* The caption the chapter writes under the form, naming the
               file and line it came from, belongs to the panel too.  It
               is read before the block moves, because moving it is what
               takes the caption out of reach. */
            var caption = block.nextElementSibling;
            block.parentNode!.insertBefore(panel, block);
            panel.appendChild(block);
            if (caption && caption.tagName === "P" &&
                /^Source: /.test(caption.textContent)) {
                caption.className = "dk-source-file";
                panel.appendChild(caption);
                linkSourceCaption(caption);
            }
            panel.addEventListener("toggle", function () {
                if (!panel.open || panel.getAttribute("data-dk-coloured")) {
                    return;
                }
                panel.setAttribute("data-dk-coloured", "yes");
                source.innerHTML = colourise(source.textContent);
            });
        });
    }

    /* A docstring's own example is code a reader wants to run, so it gets
       the same button; the code inside a source panel keeps its own. */
    function addExampleCopies(): void {
        each(document.querySelectorAll("div.example"), function (block) {
            if (block.closest("details.dk-source")) {
                return;
            }
            var pre = block.querySelector("pre");
            if (!pre) {
                return;
            }
            /* A diagram's example is mermaid source with the marker this
               page looks for on the end; the reader wants the diagram. */
            var diagram = diagramSource(pre);
            block.appendChild(diagram
                ? copyButton("Copy this diagram's source", diagram)
                : copyButton("Copy this example", pre.textContent));
        });
    }

    /* --- the overview, as an outline ---------------------------------- */

    /* The chapter writes each module's overview as a plain list of a name
       and a sentence.  Here it becomes the outline an editor shows: the
       kind of thing, the name with the arguments it takes, and the
       sentence, with the kinds a reader can narrow the list down to. */

    var SHORT_KIND: Record<string, string> = {
        "Macro": "macro",
        "Procedure": "proc",
        "Variable": "var",
        "Parameter": "param",
        "Record type": "record",
        "Record Type": "record",
        "Record": "record"
    };

    function shortKind(kind: string): string {
        return SHORT_KIND[kind] || (kind ? kind.toLowerCase() : "name");
    }

    function kindLabel(kind: string): string {
        return kind.charAt(0).toUpperCase() + kind.slice(1);
    }

    /* The definition a name in the overview points at: the anchor sits
       before the card, and a heading's id sits on the card. */
    function definitionFor(link: Element): Element | null {
        var target = targetOf(link);
        if (!target) {
            return null;
        }
        if (target.tagName === "DL") {
            return target;
        }
        var owner = target.closest ? target.closest("dl.def-block") : null;
        if (owner) {
            return owner;
        }
        var next = target.nextElementSibling;
        if (next && next.tagName !== "DL") {
            next = next.nextElementSibling;
        }
        return next && next.tagName === "DL" ? next : null;
    }

    function outlineRow(item: Element): HTMLLIElement | null {
        var link = item.querySelector("a[href^='#']");
        if (!link) {
            return null;
        }
        var block = definitionFor(link);
        var kind = block ? kindOf(block) : "";
        var name = (block ? nameOf(block) : "") || tidy(link.textContent);
        var signature = block ? signatureOf(block) : "";

        var row = document.createElement("li");
        row.className = "dk-outline-row";
        row.setAttribute("data-dk-kind", shortKind(kind));

        var badge = document.createElement("span");
        badge.className = "dk-outline-kind";
        badge.textContent = shortKind(kind);
        badge.title = kind || "name";

        var cell = document.createElement("div");
        cell.className = "dk-outline-name";
        cell.appendChild(link);

        if (signature && signature !== name) {
            var rest = signature.slice(name.length).replace(/^\s+/, "");
            if (rest) {
                var takes = document.createElement("span");
                takes.className = "dk-outline-signature";
                takes.textContent = rest;
                cell.appendChild(takes);
            }
        }

        /* What the chapter wrote after the name is the sentence beside it,
           moved as the nodes it was so its links and code stay. */
        var summary = document.createElement("div");
        summary.className = "dk-outline-summary";
        var node = link.nextSibling;
        while (node) {
            var following = node.nextSibling;
            summary.appendChild(node);
            node = following;
        }
        if (summary.firstChild && summary.firstChild.nodeType === 3) {
            summary.firstChild.textContent =
                (summary.firstChild.textContent || "").replace(/^\s*[—–-]\s*/, "");
        }

        row.appendChild(badge);
        row.appendChild(cell);
        row.appendChild(summary);
        return row;
    }

    function outlineFor(heading: Element):
        { list: Element; rows: HTMLLIElement[] } | null {
        var list = heading.nextElementSibling;
        while (list && list.tagName !== "UL") {
            list = list.nextElementSibling;
        }
        if (!list || !list.classList.contains("itemize")) {
            return null;
        }

        var rows: HTMLLIElement[] = [];
        each(list.children, function (item) {
            var row = outlineRow(item);
            if (row) {
                rows.push(row);
            }
        });
        if (!rows.length) {
            return null;
        }

        list.textContent = "";
        list.className = "itemize dk-outline";
        each(rows, function (row) {
            list!.appendChild(row);
        });

        var bar = document.createElement("div");
        bar.className = "dk-outline-bar";
        var count = document.createElement("span");
        count.className = "dk-outline-count";
        bar.appendChild(count);

        function say(shown: number): void {
            count.textContent = shown === rows.length
                ? rows.length + (rows.length === 1 ? " name" : " names")
                : shown + " of " + rows.length + " names";
        }
        say(rows.length);

        var kinds: string[] = [];
        each(rows, function (row) {
            var kind = row.getAttribute("data-dk-kind") || "";
            if (kinds.indexOf(kind) === -1) {
                kinds.push(kind);
            }
        });

        var chips: HTMLButtonElement[] = [];
        if (kinds.length > 1) {
            var chip = function (label: string, kind: string): HTMLButtonElement {
                var button = document.createElement("button");
                button.type = "button";
                button.className = "dk-outline-kind-filter";
                button.textContent = label;
                button.setAttribute("aria-pressed", kind === "all" ? "true" : "false");
                button.addEventListener("click", function () {
                    var shown = 0;
                    each(rows, function (row) {
                        var hit = kind === "all" || row.getAttribute("data-dk-kind") === kind;
                        row.hidden = !hit;
                        if (hit) {
                            shown += 1;
                        }
                    });
                    each(chips, function (other) {
                        other.setAttribute("aria-pressed",
                                           other === button ? "true" : "false");
                    });
                    say(shown);
                });
                chips.push(button);
                return button;
            };
            bar.appendChild(chip("All", "all"));
            each(kinds.sort(), function (kind) {
                bar.appendChild(chip(kindLabel(kind), kind));
            });
        }

        heading.parentNode!.insertBefore(bar, list);
        return { list: list, rows: rows };
    }

    function buildOutlines(): void {
        each(document.querySelectorAll("h3.subsection, h4.subsection, h3.heading, h4.heading"), function (heading) {
            if (tidy(heading.textContent).toLowerCase() !== "overview") {
                return;
            }
            outlineFor(heading);
        });
    }

    /* --- the index ---------------------------------------------------- */

    function targetOf(link: Element): HTMLElement | null {
        var href = link.getAttribute("href") || "";
        if (href.charAt(0) !== "#") {
            return null;
        }
        return document.getElementById(href.slice(1));
    }

    function anchorTarget(block: Element, position: number): Element {
        var anchor = block.previousElementSibling;
        while (anchor && !(anchor.tagName === "A" && anchor.id)) {
            anchor = anchor.previousElementSibling;
        }
        if (anchor) {
            return anchor;
        }
        var id = "dk-definition-" + position;
        block.id = id;
        return block;
    }

    /* --- the whole manual -------------------------------------------- */

    /* The chapter's index, written beside it: every module, section and
       name, so that the filter on a module page can reach the rest of the
       manual without going home first. */
    var manualIndex: ManualIndex | false | null = null;
    var manualWaiting: ((data: ManualIndex | null) => void)[] | null = null;

    function manualBase(): string {
        var base = "";
        each(document.scripts, function (tag) {
            if (tag.src && /dokgen\.js(?:\?|$)/.test(tag.src)) {
                base = tag.src.replace(/[^\/]*$/, "");
            }
        });
        return base;
    }

    /* A page writes a caption for every definition it holds, and each of
       them wants the index: they wait on the one request rather than ask
       for the file once apiece.  A request that fails is not made again,
       so a chapter built without an index is not asked for on every
       keystroke. */
    function loadManual(done: (data: ManualIndex | null) => void): void {
        if (manualIndex !== null) {
            done(manualIndex || null);
            return;
        }
        if (!window.fetch || !window.JSON) {
            done(null);
            return;
        }
        if (manualWaiting) {
            manualWaiting.push(done);
            return;
        }
        manualWaiting = [done];
        var settle = function (data: ManualIndex | null): void {
            if (!manualWaiting) {
                return;
            }
            manualIndex = data || false;
            var waiting = manualWaiting;
            manualWaiting = null;
            each(waiting, function (callback) {
                callback(manualIndex || null);
            });
        };
        window.fetch(manualBase() + "dokgen-index.json")
            .then(function (response) {
                return response.ok ? response.json() : null;
            })
            .then(settle)
            .catch(function () {
                settle(null);
            });
    }

    /* texi2any names a page or an anchor after its node, escaping every
       character it cannot put in a URL: an underscore is _005f, a hyphen
       _002d.  A link the page builds has to speak the same language. */
    function htmlTarget(name: string): string {
        return String(name).replace(/[^A-Za-z0-9]/g, function (character) {
            var code = character.charCodeAt(0).toString(16);
            while (code.length < 4) {
                code = "0" + code;
            }
            return "_" + code;
        });
    }

    function entryHref(entry: ManualEntry): string {
        var anchor = entry.anchor ? "#" + htmlTarget(entry.anchor) : "";
        if (document.body.classList.contains("dk-flat")) {
            return anchor || "#" + htmlTarget(entry.node);
        }
        return htmlTarget(entry.node) + ".html" + anchor;
    }

    function moduleEntry(data: ManualIndex, entry: ManualEntry): ManualEntry | null {
        var found: ManualEntry | null = null;
        each(data.entries, function (candidate) {
            if (candidate.kind === "section" && candidate.node === entry.node) {
                found = candidate;
            }
        });
        return found;
    }

    /* The module whose page this is, or null on the chapter page and in a
       manual that is one page. */
    function pageModule(data: ManualIndex | null): ManualEntry | null {
        if (!data || !data.entries || document.body.classList.contains("dk-flat")) {
            return null;
        }
        var heading = document.querySelector("h3.section, h2.section, h4.subsection");
        if (!heading) {
            return null;
        }
        var label = tidy(heading.textContent);
        var found: ManualEntry | null = null;
        each(data.entries, function (entry) {
            if (entry.kind === "section" && entry.label === label) {
                found = entry;
            }
        });
        return found;
    }

    /* Where this page sits in the chapter, and the modules either side of
       it: a split manual's module page otherwise says nothing about its
       place, and reading in order means going home between modules. */
    function wireTrail(): void {
        loadManual(function (data) {
            if (!data) {
                return;
            }
            const here = pageModule(data);
            if (!here) {
                return;
            }
            var modules: ManualEntry[] = [];
            each(data.entries, function (entry) {
                if (entry.kind === "section") {
                    modules.push(entry);
                }
            });
            var at = -1;
            each(modules, function (entry, position) {
                if (entry.node === here!.node) {
                    at = position;
                }
            });
            var chapter: ManualEntry | null = null;
            each(data.entries, function (entry) {
                if (entry.kind === "chapter") {
                    chapter = entry;
                }
            });
            /* The loop assigns from a callback, which is a write the flow
               after it cannot see: the type is said again here. */
            var chapterEntry = chapter as ManualEntry | null;

            var heading = document.querySelector("h3.section, h2.section, h4.subsection");
            if (!heading) {
                return;
            }
            var trail = document.createElement("nav");
            trail.className = "dk-trail";
            trail.setAttribute("aria-label", "You are here");
            if (chapterEntry) {
                var home = document.createElement("a");
                home.href = htmlTarget(chapterEntry.node) + ".html";
                home.textContent = chapterEntry.label;
                trail.appendChild(home);
                var slash = document.createElement("span");
                slash.textContent = "/";
                trail.appendChild(slash);
            }
            var itself = document.createElement("span");
            itself.className = "dk-trail-here";
            itself.textContent = here!.label;
            trail.appendChild(itself);
            heading.parentNode!.insertBefore(trail, heading);

            if (at === -1 || modules.length < 2) {
                return;
            }
            var pager = document.createElement("nav");
            pager.className = "dk-pager";
            pager.setAttribute("aria-label", "Modules");
            var step = function (entry: ManualEntry, relation: string,
                                 side: string): void {
                var box = document.createElement("div");
                box.className = "dk-pager-" + side;
                var label = document.createElement("span");
                label.textContent = relation;
                var link = document.createElement("a");
                link.href = entryHref(entry);
                link.textContent = entry.label;
                box.appendChild(label);
                box.appendChild(link);
                pager.appendChild(box);
            };
            if (at > 0) {
                step(modules[at - 1], "Previous", "prev");
            }
            if (at < modules.length - 1) {
                step(modules[at + 1], "Next", "next");
            }
            if (pager.children.length) {
                heading.parentNode!.appendChild(pager);
            }
        });
    }

    /* "Source: src/dokgen/data.scm:231", linked when the chapter was built
       with the repository its source paths hang from. */
    function linkSourceCaption(caption: Element): void {
        var text = caption.textContent.replace(/^Source: /, "").trim();
        var colon = text.lastIndexOf(":");
        if (colon === -1) {
            return;
        }
        var path = text.slice(0, colon);
        var line = text.slice(colon + 1);
        if (!/^[0-9]+$/.test(line) || !path) {
            return;
        }
        loadManual(function (data) {
            if (!data || !data.repository) {
                return;
            }
            var link = document.createElement("a");
            link.href = data.repository.replace(/\/+$/, "") + "/" + path +
                "#L" + line;
            link.textContent = text;
            caption.textContent = "Source: ";
            caption.appendChild(link);
        });
    }

    function buildIndex(): Index | null {
        var toc = document.querySelector("ul.mini-toc");
        var blocks = definitions();
        if (!toc && !blocks.length) {
            return null;
        }

        var nav = document.createElement("nav");
        nav.className = "dk-index";
        nav.id = "dk-index";
        nav.setAttribute("aria-label", "Contents");

        var head = document.createElement("div");
        head.className = "dk-index-head";
        var title = document.createElement("h2");
        title.textContent = titleOfPage();
        title.title = title.textContent;
        var expand = indexTool("Expand every group", EXPAND_ICON);
        var collapse = indexTool("Collapse every group", COLLAPSE_ICON);
        var close = createIcon("✕", "Close the contents");
        close.className += " dk-index-close";
        head.appendChild(title);
        head.appendChild(expand);
        head.appendChild(collapse);
        head.appendChild(close);
        nav.appendChild(head);

        /* The manual's own title above the page's, and what the page holds
           below it: the two things a reference says about itself before
           its list. */
        var site = document.querySelector("h1.settitle");
        if (site && tidy(site.textContent)) {
            var kicker = document.createElement("p");
            kicker.className = "dk-index-site";
            kicker.textContent = tidy(site.textContent);
            nav.appendChild(kicker);
        }

        var meta = document.createElement("p");
        meta.className = "dk-index-meta";
        nav.appendChild(meta);

        var filter = document.createElement("input");
        filter.type = "search";
        filter.className = "dk-index-filter";
        filter.placeholder = "Filter the contents…";
        filter.setAttribute("aria-label", "Filter the contents of this page");
        nav.appendChild(filter);

        var scroll = document.createElement("div");
        scroll.className = "dk-index-scroll";
        var list = document.createElement("ul");
        list.className = "dk-nav";
        var empty = document.createElement("p");
        empty.className = "dk-index-empty";
        empty.textContent = "Nothing here matches.";
        empty.hidden = true;
        scroll.appendChild(list);
        scroll.appendChild(empty);
        var elsewhere = document.createElement("section");
        elsewhere.className = "dk-elsewhere";
        elsewhere.hidden = true;
        var elsewhereTitle = document.createElement("h3");
        elsewhereTitle.textContent = "Elsewhere in the manual";
        var elsewhereList = document.createElement("ul");
        elsewhere.appendChild(elsewhereTitle);
        elsewhere.appendChild(elsewhereList);
        scroll.appendChild(elsewhere);
        nav.appendChild(scroll);

        var groups: IndexGroup[] = [];
        var entries: IndexEntry[] = [];
        var position = 0;

        function entryFor(block: Element): IndexEntry | null {
            var name = nameOf(block) || signatureOf(block);
            if (!name) {
                return null;
            }
            var anchor = anchorTarget(block, position++);
            var item = document.createElement("li");
            var link = document.createElement("a");
            link.className = "dk-def-link";
            link.href = "#" + anchor.id;
            link.title = signatureOf(block) || name;
            var kind = document.createElement("span");
            kind.className = "dk-kind";
            /* The short word, and on one line: a name that wraps to three
               lines makes a page of six hundred of them a column of text
               to wade through instead of a list to scan. */
            kind.textContent = shortKind(kindOf(block));
            link.appendChild(kind);
            link.appendChild(document.createTextNode(name));
            item.appendChild(link);
            addPermalink(block, anchor);
            return {
                li: item,
                link: link,
                block: block,
                anchor: anchor,
                group: null,
                text: (kindOf(block) + " " + signatureOf(block) + " " + summaryOf(block)).toLowerCase()
            };
        }

        function openGroup(group: IndexGroup, open: boolean): void {
            if (!group.list) {
                return;
            }
            group.list.hidden = !open;
            group.toggle!.setAttribute("aria-expanded", open ? "true" : "false");
            group.li.classList.toggle("dk-open", open);
        }

        function headingLevel(heading: Element): number {
            /* The top node is an unnumbered chapter, not a container for
               the numbered ones: the index lists it beside them. */
            if (heading.tagName === "H1") {
                return 2;
            }
            if (heading.classList.contains("chapter")) {
                return 2;
            }
            return heading.classList.contains("section") ? 3 : 4;
        }

        function headingTarget(heading: Element): Element {
            var box = heading.parentElement;
            while (box && !box.id) {
                box = box.parentElement;
            }
            var target = box && box.id ? box : heading;
            if (!target.id) {
                target.id = "dk-" + tidy(heading.textContent).toLowerCase().replace(/[^a-z0-9]+/g, "-");
            }
            return target;
        }

        function headingGroup(heading: Element): IndexGroup {
            var label = tidy(heading.textContent);
            var item = document.createElement("li");
            item.className = "dk-group";
            var row = document.createElement("div");
            row.className = "dk-row";
            var target = headingTarget(heading);
            var anchor = document.createElement("a");
            anchor.href = "#" + target.id;
            anchor.textContent = label;
            anchor.title = label;
            row.appendChild(anchor);
            item.appendChild(row);
            var children = document.createElement("ul");
            children.hidden = true;
            item.appendChild(children);
            return {
                li: item,
                row: row,
                link: anchor,
                target: target,
                label: label.toLowerCase(),
                entries: [],
                list: children,
                toggle: null,
                depth: 0,
                parent: null
            };
        }

        /* How many names a group holds, counting the ones its
           subsections hold: a module of forty procedures under four
           headings is four names to a reader who asks what is in it, and
           a row that says `0' beside every module says nothing at all. */
        function deepCount(group: IndexGroup): number {
            var total = group.entries.length;
            each(groups, function (other) {
                var holder = other.parent;
                while (holder) {
                    if (holder === group) {
                        total += other.entries.length;
                        break;
                    }
                    holder = holder.parent;
                }
            });
            return total;
        }

        function countIn(group: IndexGroup): void {
            var total = deepCount(group);
            /* A chapter of prose has no names of its own, and a `0' beside
               it is a number a reader has to read and then ignore. */
            if (!total) {
                return;
            }
            var count = document.createElement("span");
            count.className = "dk-count";
            count.textContent = String(total);
            count.title = total + (total === 1 ? " name" : " names");
            group.link.appendChild(count);
        }

        function finishGroup(group: IndexGroup): void {
            if (!group.list || !group.list.children.length) {
                if (group.list) {
                    group.list.remove();
                    group.list = null;
                }
                var spacer = document.createElement("span");
                spacer.className = "dk-toggle dk-toggle-empty";
                group.row.insertBefore(spacer, group.link);
                return;
            }
            var toggle = document.createElement("button");
            toggle.type = "button";
            toggle.className = "dk-toggle";
            toggle.setAttribute("aria-expanded", "false");
            toggle.setAttribute("aria-label", "Show what " + group.link.textContent + " contains");
            toggle.addEventListener("click", function () {
                openGroup(group, !!group.list!.hidden);
            });
            group.row.insertBefore(toggle, group.link);
            group.toggle = toggle;
            countIn(group);
        }

        /* A page that holds its own sections is indexed from its
           headings, which is the whole page even in a single-page manual. */
        function buildTree(): void {
            var stack: { level: number; group: IndexGroup }[] = [];
            each(document.querySelectorAll("h1, h2.chapter, h3.section, h4.subsection, dl.def-block"), function (node) {
                if (node.classList.contains("settitle")) {
                    return;
                }
                if (node.tagName === "DL") {
                    var entry = entryFor(node);
                    if (!entry) {
                        return;
                    }
                    var holder = stack.length ? stack[stack.length - 1].group : null;
                    entry.group = holder;
                    if (holder) {
                        holder.entries.push(entry);
                        holder.list!.appendChild(entry.li);
                    } else {
                        list.appendChild(entry.li);
                    }
                    entries.push(entry);
                    return;
                }
                var level = headingLevel(node);
                while (stack.length && stack[stack.length - 1].level >= level) {
                    stack.pop();
                }
                var group = headingGroup(node);
                var parent = stack.length ? stack[stack.length - 1].group : null;
                group.depth = parent ? parent.depth + 1 : 0;
                if (parent) {
                    group.parent = parent;
                    parent.list!.appendChild(group.li);
                } else {
                    list.appendChild(group.li);
                }
                stack.push({ level: level, group: group });
                groups.push(group);
            });
            each(groups, finishGroup);
        }

        function groupFor(link: HTMLAnchorElement): IndexGroup {
            var label = tidy(link.textContent);
            var target = targetOf(link);
            var item = document.createElement("li");
            item.className = "dk-group";
            var row = document.createElement("div");
            row.className = "dk-row";
            var anchor = document.createElement("a");
            anchor.href = link.getAttribute("href") || "";
            anchor.textContent = label;
            anchor.title = label;
            var group: IndexGroup = { li: item, row: row, link: anchor, target: target, label: label.toLowerCase(), entries: [], list: null, toggle: null, parent: null, depth: 0 };

            if (target) {
                each(target.querySelectorAll("dl.def-block"), function (block) {
                    var entry = entryFor(block);
                    if (!entry) {
                        return;
                    }
                    entry.group = group;
                    group.entries.push(entry);
                });
            }

            if (group.entries.length) {
                var toggle = document.createElement("button");
                toggle.type = "button";
                toggle.className = "dk-toggle";
                toggle.setAttribute("aria-expanded", "false");
                toggle.setAttribute("aria-label", "Show what " + label + " contains");
                toggle.addEventListener("click", function () {
                    openGroup(group, !!group.list!.hidden);
                });
                row.appendChild(toggle);
                group.toggle = toggle;
                group.list = document.createElement("ul");
                group.list.hidden = true;
                each(group.entries, function (entry) {
                    group.list!.appendChild(entry.li);
                });
            } else {
                var spacer = document.createElement("span");
                spacer.className = "dk-toggle dk-toggle-empty";
                row.appendChild(spacer);
            }

            row.appendChild(anchor);
            item.appendChild(row);
            if (group.list) {
                item.appendChild(group.list);
            }
            if (group.entries.length) {
                countIn(group);
            }
            return group;
        }

        /* A chapter page of a split manual has no sections of its own: its
           mini-toc names the pages that follow, so that is the tree. */
        if (document.querySelector(".section-level-extent, .subsection-level-extent")) {
            buildTree();
        } else if (toc) {
            each(toc.children, function (item) {
                var link = item.querySelector("a");
                if (!link) {
                    return;
                }
                var group = groupFor(link);
                list.appendChild(group.li);
                groups.push(group);
                each(group.entries, function (entry) {
                    entries.push(entry);
                });
            });
        }

        if (!groups.length) {
            each(blocks, function (block) {
                var entry = entryFor(block);
                if (!entry) {
                    return;
                }
                list.appendChild(entry.li);
                entries.push(entry);
            });
        }

        if (!groups.length && !entries.length) {
            return null;
        }

        /* A reference index shows its shape before it is touched: the
           top level is open, so a chapter lists its sections (or a
           module its subsections) without a click.  The definitions
           below them stay folded until a section is opened. */
        each(groups, function (group) {
            if (group.depth === 0 && group.list) {
                openGroup(group, true);
            }
        });

        /* The definition being read is marked as it scrolls, and the
           group that holds it opens, so the index says where the reader
           is even after a jump from a link.  The bar says the same thing
           in two words, which is the copy a reader looks at. */
        var active: IndexEntry | IndexGroup | null = null;
        function activate(item: IndexEntry | IndexGroup): void {
            showTrail(item);
            if (active === item) {
                return;
            }
            if (active) {
                active.link.removeAttribute("aria-current");
            }
            active = item;
            item.link.setAttribute("aria-current", "location");
            var holder: IndexGroup | null =
                "group" in item ? item.group : item.parent;
            while (holder) {
                if (holder.list && holder.list.hidden) {
                    openGroup(holder, true);
                }
                holder = holder.parent;
            }
            var linkBox = item.link.getBoundingClientRect();
            var scrollBox = scroll.getBoundingClientRect();
            if (linkBox.top < scrollBox.top || linkBox.bottom > scrollBox.bottom) {
                scroll.scrollTop += linkBox.top - scrollBox.top - scrollBox.height / 2;
            }
        }

        /* The bar marks the heading or definition being read: the last one
           whose top has passed under the bar is the one in view. */
        var byTarget = new Map<Element, IndexEntry | IndexGroup>();
        each(groups, function (group) {
            if (group.target) {
                byTarget.set(group.target, group);
            }
        });
        each(entries, function (entry) {
            byTarget.set(entry.anchor, entry);
        });
        var watched: Element[] = [];
        each(document.querySelectorAll(".top-level-extent, .chapter-level-extent, .section-level-extent, .subsection-level-extent, a.anchor, dl.def-block"), function (target) {
            if (byTarget.has(target)) {
                watched.push(target);
            }
        });
        /* The reader's place is read from offsets measured once, not from
           a rectangle per card per frame: a page of five hundred
           definitions carries a thousand of them, and measuring all of
           them on every frame is what makes it stutter.  The offsets are
           in document order, so the one in view is a binary search away
           and a frame reads no layout at all. */
        var marks: { at: number; item: IndexEntry | IndexGroup }[] = [];
        var line = 96;

        function measure(): void {
            var bar = document.querySelector(".dk-bar");
            line = (bar ? bar.getBoundingClientRect().height : 44) + 32;
            var list: { at: number; item: IndexEntry | IndexGroup }[] = [];
            each(watched, function (target) {
                list.push({
                    at: target.getBoundingClientRect().top + window.scrollY,
                    item: byTarget.get(target)!
                });
            });
            list.sort(function (first, second) {
                return first.at - second.at;
            });
            marks = list;
        }

        function place(): void {
            var y = window.scrollY + line;
            var low = 0;
            var high = marks.length - 1;
            var found: IndexEntry | IndexGroup | null = null;
            while (low <= high) {
                var middle = (low + high) >> 1;
                if (marks[middle].at <= y) {
                    found = marks[middle].item;
                    low = middle + 1;
                } else {
                    high = middle - 1;
                }
            }
            if (!found && groups.length) {
                found = groups[0];
            }
            if (found) {
                activate(found);
            }
        }

        var waiting = false;
        var progress: HTMLElement | null | false = null;

        function frame(): void {
            waiting = false;
            if (progress === null) {
                progress = document.querySelector(".dk-progress") || false;
            }
            place();
            if (progress) {
                var room = document.documentElement.scrollHeight - window.innerHeight;
                progress.style.width = (room > 0
                    ? Math.min(100, (window.scrollY / room) * 100)
                    : 0) + "%";
            }
        }

        function later(): void {
            if (!waiting) {
                waiting = true;
                window.requestAnimationFrame(frame);
            }
        }

        if (watched.length) {
            measure();
            window.addEventListener("scroll", later, { passive: true });
            window.addEventListener("resize", function () {
                measure();
                later();
            });
            /* Web fonts and a diagram land after the first paint and move
               every offset with them. */
            window.addEventListener("load", function () {
                measure();
                later();
            });
            place();
        }

        /* A reader who knows the name but not its punctuation types the
           initials of its words: dgc finds dokgen_005fcli_005fcall, and
           the filter says how much of the page is left. */
        function subsequence(text: string, needle: string): boolean {
            var at = 0;
            for (var index = 0; index < needle.length; index += 1) {
                at = text.indexOf(needle.charAt(index), at);
                if (at === -1) {
                    return false;
                }
                at += 1;
            }
            return true;
        }

        function matches(text: string, needle: string): boolean {
            return needle === ""
                || text.indexOf(needle) !== -1
                || subsequence(text, needle);
        }

        filter.addEventListener("input", function () {
            var needle = filter.value.trim().toLowerCase();
            var found = 0;
            each(groups, function (group) {
                var shown = 0;
                each(group.entries, function (entry) {
                    var hit = matches(entry.text, needle);
                    entry.li.hidden = !hit;
                    if (hit) {
                        shown += 1;
                    }
                });
                var named = needle !== "" && matches(group.label, needle);
                group.li.hidden = needle !== "" && !named && shown === 0;
                if (group.list) {
                    openGroup(group, needle !== "");
                }
                if (!group.li.hidden) {
                    found += 1;
                }
            });
            each(entries, function (entry) {
                if (entry.group) {
                    return;
                }
                var hit = matches(entry.text, needle);
                entry.li.hidden = !hit;
                if (!entry.li.hidden) {
                    found += 1;
                }
            });
            /* A matching definition can sit under a group whose own title
               does not match: the path to it is shown with it. */
            if (needle !== "") {
                for (var index = groups.length - 1; index >= 0; index -= 1) {
                    var group = groups[index];
                    if (!group.li.hidden && group.parent) {
                        group.parent.li.hidden = false;
                    }
                }
            }
            /* What the filter found, out of what there was to find: the
               index says both rather than leaving the reader to wonder. */
            var visible = 0;
            for (var at = 0; at < entries.length; at += 1) {
                if (!entries[at].li.hidden &&
                    (!entries[at].group || !entries[at].group!.li.hidden)) {
                    visible += 1;
                }
            }
            /* With a filter on, the indentation and the twisties are
               spending width a long name needs: every row below is a hit,
               and the tree it hangs in is already open. */
            body.classList.toggle("dk-filtering", needle !== "");
            meta.textContent = needle === ""
                ? metaText
                : entries.length
                    ? visible + " of " + entries.length +
                        (entries.length === 1 ? " name" : " names")
                    : found + (found === 1 ? " section" : " sections");
            empty.hidden = !(needle !== "" && found === 0);
            showElsewhere(needle);
            /* Clearing the filter should not hide the reader's place. */
            if (needle === "" && active && "group" in active && active.group) {
                openGroup(active.group, true);
            }
        });

        /* The filter is where a reader lands after pressing /: the arrow
           keys walk the rows it left, so a name is a keystroke away and
           not a reach for the mouse. */
        filter.addEventListener("keydown", function (event) {
            if (event.key !== "ArrowDown" && event.key !== "ArrowUp" && event.key !== "Escape") {
                return;
            }
            if (event.key === "Escape") {
                filter.value = "";
                filter.dispatchEvent(new Event("input"));
                return;
            }
            var links: HTMLAnchorElement[] = [];
            each(nav.querySelectorAll<HTMLAnchorElement>("a[href^='#']"), function (link) {
                var item = link.closest("li") as HTMLElement | null;
                if (item && !item.hidden && link.getClientRects().length) {
                    links.push(link);
                }
            });
            if (!links.length) {
                return;
            }
            event.preventDefault();
            var at = links.indexOf(document.activeElement as HTMLAnchorElement);
            var next = event.key === "ArrowDown"
                ? Math.min(at + 1, links.length - 1)
                : Math.max(at - 1, 0);
            links[next].focus();
        });

        /* A result on another page, so the filter on a module page can
           reach the whole chapter: the index it reads is written beside
           the chapter by the build. */
        function showElsewhere(needle: string): void {
            if (needle.length < 2 || document.body.classList.contains("dk-flat")) {
                elsewhere.hidden = true;
                return;
            }
            loadManual(function (data) {
                if (!data) {
                    return;
                }
                var here = pageModule(data);
                var rows: ManualEntry[] = [];
                if (data && data.entries) {
                    each(data.entries, function (entry) {
                        if (rows.length >= 12 || entry.kind === "chapter") {
                            return;
                        }
                        /* What this page already lists is in the index
                           above; the point of this list is the rest. */
                        if (here && entry.node === here.node) {
                            return;
                        }
                        var haystack = entry.label.toLowerCase();
                        if (matches(haystack, needle) ||
                            (entry.category &&
                             matches(entry.category.toLowerCase(), needle))) {
                            rows.push(entry);
                        }
                    });
                }
                elsewhereList.textContent = "";
                each(rows, function (entry) {
                    var item = document.createElement("li");
                    var link = document.createElement("a");
                    link.href = entryHref(entry);
                    link.textContent = entry.label;
                    item.appendChild(link);
                    var where = document.createElement("small");
                    var module = moduleEntry(data, entry);
                    where.textContent = entry.kind === "section"
                        ? "module"
                        : shortKind(entry.category || "") +
                          (module ? " in " + module.label : "");
                    item.appendChild(where);
                    elsewhereList.appendChild(item);
                });
                elsewhere.hidden = rows.length === 0;
                elsewhereTitle.textContent = rows.length === 1
                    ? "One match elsewhere in the manual"
                    : rows.length + " matches elsewhere in the manual";
            });
        }

        /* What the page holds.  A chapter page of a split manual lists the
           pages that follow and no name of its own, so it says its sections
           and stops rather than counting a zero. */
        var metaText = groups.length
            ? groups.length + (groups.length === 1 ? " section" : " sections")
            : "";
        if (entries.length) {
            metaText += (metaText ? " · " : "") + entries.length
                + (entries.length === 1 ? " name" : " names");
        }
        meta.textContent = metaText;

        expand.addEventListener("click", function () {
            each(groups, function (group) {
                if (group.list) {
                    openGroup(group, true);
                }
            });
        });
        collapse.addEventListener("click", function () {
            each(groups, function (group) {
                if (group.list) {
                    openGroup(group, false);
                }
            });
        });

        return {
            nav: nav,
            filter: filter,
            close: close,
            groups: groups,
            entries: entries,
            remeasure: measure
        };
    }

    /* --- the keys ----------------------------------------------------- */

    /* j and k walk the definitions the way an editor walks a buffer, so a
       module can be read with a hand on the keyboard; t returns to the
       top.  A field or a modifier keeps the letters for itself. */
    function wireKeys(entries: IndexEntry[]): void {
        if (!entries.length) {
            return;
        }
        document.addEventListener("keydown", function (event) {
            if (event.metaKey || event.ctrlKey || event.altKey || event.repeat) {
                return;
            }
            if (event.key !== "j" && event.key !== "k" && event.key !== "t") {
                return;
            }
            var field = event.target as HTMLElement | null;
            if (field && (field.isContentEditable ||
                          /^(input|textarea|select)$/i.test(field.tagName))) {
                return;
            }
            var still = window.matchMedia
                && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
            var behaviour: ScrollBehavior = still ? "auto" : "smooth";
            if (event.key === "t") {
                event.preventDefault();
                window.scrollTo({ top: 0, behavior: behaviour });
                return;
            }
            var bar = document.querySelector(".dk-bar");
            var line = (bar ? bar.getBoundingClientRect().bottom : 0) + 8;
            var here = -1;
            for (var at = 0; at < entries.length; at += 1) {
                if (entries[at].anchor.getBoundingClientRect().top <= line) {
                    here = at;
                } else {
                    break;
                }
            }
            var next = event.key === "j"
                ? Math.min(here + 1, entries.length - 1)
                : Math.max(here - 1, 0);
            event.preventDefault();
            entries[next].anchor.scrollIntoView({ behavior: behaviour, block: "start" });
        });
    }

    /* --- the bar and the drawer --------------------------------------- */

    function createIcon(label: string, description: string): HTMLButtonElement {
        var button = document.createElement("button");
        button.type = "button";
        button.className = "dk-icon";
        button.textContent = label;
        button.title = description;
        button.setAttribute("aria-label", description);
        return button;
    }

    /* A small button in the index's own head: the same piece as the bar's
       icons, one step quieter. */
    function indexTool(description: string, paths: string): HTMLButtonElement {
        var button = createIcon("", description);
        button.className = "dk-index-tool";
        /* Drawn rather than typed: a boxed plus from a fallback font is a
           different shape at every size, and reads as chrome beside the
           chevrons the rows carry. */
        button.innerHTML = "<svg class=\"dk-glyph\" viewBox=\"0 0 20 20\""
            + " aria-hidden=\"true\" focusable=\"false\">" + paths + "</svg>";
        return button;
    }

    var EXPAND_ICON = "<path d=\"M10 4.5v11\"/><path d=\"M4.5 10h11\"/>";
    var COLLAPSE_ICON = "<path d=\"M4.5 10h11\"/>";

    /* The bar's trail: where the reader is, in the bar rather than only in
       an index they have to look away from the page to read.  A page of a
       thousand definitions is a page where `where am I' is the question a
       reader asks most, and the answer fits in two words. */
    var crumb: HTMLElement | null = null;
    var crumbShown = "";

    function trailLabel(group: IndexGroup): string {
        /* The count is a child of the same link, and is not part of the
           name the reader is being told. */
        var first = group.link.firstChild;
        return tidy(first && first.nodeValue ? first.nodeValue : group.link.textContent);
    }

    function showTrail(item: IndexEntry | IndexGroup): void {
        if (!crumb) {
            return;
        }
        var chain: IndexGroup[] = [];
        var holder: IndexGroup | null = "group" in item ? item.group : item;
        while (holder) {
            chain.unshift(holder);
            holder = holder.parent;
        }
        /* The chapter is the page, and the bar already names it. */
        var parts = chain.filter(function (group) {
            return group.depth > 0;
        }).slice(-2);
        var key = parts.map(trailLabel).join(" › ");
        if (key === crumbShown) {
            return;
        }
        crumbShown = key;
        crumb.textContent = "";
        crumb.hidden = !parts.length;
        each(parts, function (group, at) {
            if (at) {
                var mark = document.createElement("span");
                mark.className = "dk-crumb-sep";
                mark.textContent = "›";
                crumb!.appendChild(mark);
            }
            var link = document.createElement("a");
            link.href = group.target && group.target.id
                ? "#" + group.target.id
                : "#";
            link.textContent = trailLabel(group);
            link.title = "Go to " + trailLabel(group);
            crumb!.appendChild(link);
        });
    }

    function pageTitle(): string {
        /* The chapter names the page; a section only does so when the
           page holds no chapter of its own. */
        var heading = document.querySelector("h2.chapter")
            || document.querySelector("h3.section")
            || document.querySelector("h4.subsection")
            || document.querySelector("h1");
        var title = heading ? tidy(heading.textContent) : "";
        if (!title) {
            title = tidy(document.title);
        }
        return title || "Contents";
    }

    /* A page that holds the whole manual is named after the manual, not
       after whichever chapter happens to come first: in one page, "Usage"
       as a title is the first of six chapters and says nothing. */
    function manualTitle(): string {
        var chapters = document.querySelectorAll("h2.chapter").length;
        var titled = document.querySelector("h1.settitle");
        if (titled && chapters >= 2) {
            return tidy(titled.textContent);
        }
        /* A manual of one chapter reads as one page, and the name it was
           given is the top node's heading: read the chapter instead and a
           site titled by hand is called after the chapter every time. */
        var top = chapters === 1 ? document.querySelector("h1.top") : null;
        return top ? tidy(top.textContent) : "";
    }

    function titleOfPage(): string {
        return manualTitle() || pageTitle();
    }

    /* texi2any titles a manual that sets none "Untitled Document"; the tab
       a reader keeps open deserves the page's own name. */
    function retitle(): void {
        if (!document.title || /^\s*(untitled document)?\s*$/i.test(document.title)) {
            document.title = titleOfPage();
        }
    }

    function buildBar(index: Index): Chrome {
        var bar = document.createElement("header");
        bar.className = "dk-bar";

        var menu = createIcon("☰", "Open the contents");
        menu.className += " dk-menu";
        menu.setAttribute("aria-controls", index.nav.id);
        menu.setAttribute("aria-expanded", "false");

        var title = document.createElement("span");
        title.className = "dk-bar-title";
        title.textContent = titleOfPage();

        var place = document.createElement("nav");
        place.className = "dk-crumb";
        place.setAttribute("aria-label", "You are here");
        place.hidden = true;
        crumb = place;

        var top = createIcon("↑", "Back to the top");
        top.className += " dk-top";
        top.hidden = true;

        var theme = createIcon("◐", "Switch between a light and a dark page");
        theme.className += " dk-theme";

        var progress = document.createElement("div");
        progress.className = "dk-progress";
        progress.setAttribute("aria-hidden", "true");

        bar.appendChild(menu);
        bar.appendChild(title);
        bar.appendChild(place);
        bar.appendChild(top);
        bar.appendChild(theme);
        bar.appendChild(progress);

        theme.addEventListener("click", function () {
            applyTheme(currentTheme() === "dark" ? "light" : "dark", true);
            redrawDiagrams();
        });
        top.addEventListener("click", function () {
            window.scrollTo({ top: 0, behavior: reduceMotion() ? "auto" : "smooth" });
        });
        var atTop = true;
        window.addEventListener("scroll", function () {
            var next = window.scrollY < 640;
            if (next !== atTop) {
                atTop = next;
                top.hidden = next;
            }
        }, { passive: true });

        return { bar: bar, menu: menu, theme: theme, top: top };
    }

    function isTyping(element: EventTarget | null): boolean {
        if (!element) {
            return false;
        }
        var field = element as HTMLElement;
        var tag = field.tagName;
        return tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT"
            || field.isContentEditable;
    }

    function wireDrawer(chrome: Chrome, index: Index): HTMLDivElement {
        var scrim = document.createElement("div");
        scrim.className = "dk-scrim";
        scrim.hidden = true;

        function open(): void {
            if (!phone.matches) {
                return;
            }
            body.classList.add("dk-index-open");
            chrome.menu.setAttribute("aria-expanded", "true");
            scrim.hidden = false;
            index.filter.focus();
        }

        function close(): void {
            var wasOpen = body.classList.contains("dk-index-open");
            body.classList.remove("dk-index-open");
            chrome.menu.setAttribute("aria-expanded", "false");
            scrim.hidden = true;
            if (wasOpen) {
                chrome.menu.focus();
            }
        }

        chrome.menu.addEventListener("click", function () {
            if (body.classList.contains("dk-index-open")) {
                close();
            } else {
                open();
            }
        });
        index.close.addEventListener("click", close);
        scrim.addEventListener("click", close);
        each(index.nav.querySelectorAll("a"), function (link) {
            link.addEventListener("click", close);
        });
        document.addEventListener("keydown", function (event) {
            if (event.key === "Escape" && body.classList.contains("dk-index-open")) {
                close();
            } else if (event.key === "/" && !isTyping(event.target)) {
                event.preventDefault();
                open();
                index.filter.focus();
            }
        });
        var onResize = function () {
            if (!phone.matches) {
                close();
            }
        };
        if (phone.addEventListener) {
            phone.addEventListener("change", onResize);
        } else {
            phone.addListener(onResize);
        }
        return scrim;
    }

    /* --- the keys, listed ---------------------------------------------- */

    /* The page answers to a handful of keys, and a reader who has not read
       the chapter's own sentence about them never learns that.  `?` is
       where a reader of a page like this one looks first. */
    var KEYS: string[][] = [
        ["/", "filter the contents"],
        ["j / k", "next or previous definition"],
        ["t", "back to the top"],
        ["?", "this list"],
        ["Esc", "close this list, or the drawing that is lit"]
    ];

    function buildKeys(): HTMLElement {
        var sheet = document.createElement("div");
        sheet.className = "dk-keys";
        sheet.hidden = true;
        sheet.setAttribute("role", "dialog");
        sheet.setAttribute("aria-modal", "true");
        sheet.setAttribute("aria-label", "The keys this page answers to");

        var panel = document.createElement("div");
        panel.className = "dk-keys-panel";
        panel.setAttribute("tabindex", "-1");
        var title = document.createElement("h2");
        title.textContent = "Keys";
        panel.appendChild(title);
        var list = document.createElement("dl");
        each(KEYS, function (row) {
            var key = document.createElement("dt");
            var cap = document.createElement("kbd");
            cap.textContent = row[0];
            key.appendChild(cap);
            var said = document.createElement("dd");
            said.textContent = row[1];
            list.appendChild(key);
            list.appendChild(said);
        });
        panel.appendChild(list);
        sheet.appendChild(panel);

        function close(): void {
            sheet.hidden = true;
        }

        function open(): void {
            sheet.hidden = false;
            panel.focus();
        }

        sheet.addEventListener("click", function (event) {
            if (event.target === sheet) {
                close();
            }
        });
        document.addEventListener("keydown", function (event) {
            if (event.key === "Escape" && !sheet.hidden) {
                event.preventDefault();
                close();
                return;
            }
            if (event.key !== "?" || isTyping(event.target)) {
                return;
            }
            event.preventDefault();
            if (sheet.hidden) {
                open();
            } else {
                close();
            }
        });
        return sheet;
    }

    function buildSkip(): HTMLAnchorElement | null {
        var target = document.querySelector(".chapter-level-extent[id], .section-level-extent[id]");
        if (!target) {
            return null;
        }
        target.setAttribute("tabindex", "-1");
        var link = document.createElement("a");
        link.className = "dk-skip";
        link.href = "#" + target.id;
        link.textContent = "Skip to the content";
        link.addEventListener("click", function () {
            (target as HTMLElement).focus();
        });
        return link;
    }

    /* --- diagrams ----------------------------------------------------- */

    var MERMAID_MARKER = "%%dokgen-mermaid";

    function diagramSource(pre: HTMLPreElement): string | null {
        var lines = pre.textContent.replace(/\s+$/, "").split("\n");
        if (lines.length < 2) {
            return null;
        }
        if (lines[lines.length - 1].replace(/\s/g, "") !== MERMAID_MARKER) {
            return null;
        }
        lines.pop();
        return lines.join("\n");
    }

    /* The image the build drew of the diagram PRE holds the source of.  It
       stands just before the source, as a bare image or in the plate the
       page moved it into, and nothing else does: a diagram the build drew
       no image of looks at the element before it and finds prose. */
    function diagramFallback(pre: HTMLPreElement): HTMLElement | null {
        var node = pre.previousElementSibling as HTMLElement | null;
        if (!node) {
            return null;
        }
        if (node.classList.contains("dk-diagram")) {
            return node;
        }
        return node.tagName === "IMG" ? node : null;
    }

    function loadMermaid(done: () => void): void {
        if (window.mermaid) {
            done();
            return;
        }
        var base = "";
        each(document.scripts, function (tag) {
            if (tag.src && /dokgen\.js(?:\?|$)/.test(tag.src)) {
                base = tag.src.replace(/[^\/]*$/, "");
            }
        });
        var script = document.createElement("script");
        script.src = base + "dokgen-mermaid.js";
        script.onload = done;
        /* A page built without the bundled renderer keeps the source. */
        script.onerror = function () {};
        document.head.appendChild(script);
    }

    /* --- diagrams ----------------------------------------------------- */

    /* The diagrams are drawn in the page's own palette: the card colour
       behind them, the accent on their edges, the text colour in their
       labels.  Reading the stylesheet instead of repeating its hex values
       is what keeps the two in step, and what lets a theme change redraw
       them rather than leave a white plate at night. */
    var drawnDiagrams: Diagram[] = [];

    /* The button that copies a diagram's source, kept from the block the
       drawing replaced so that it can sit with the drawing's own tools. */
    var keptCopies = new WeakMap<HTMLElement, HTMLElement>();

    function diagramTheme(): Record<string, string | boolean> {
        var style = window.getComputedStyle(document.documentElement);
        var colour = function (name: string, fallback: string): string {
            var value = style.getPropertyValue(name).trim();
            return value || fallback;
        };
        var plate = colour("--dk-card", "#fffdf9");
        var node = colour("--dk-signature", "#f3ece1");
        var text = colour("--dk-fg", "#232019");
        var border = colour("--dk-border", "#e3d8c8");
        var accent = colour("--dk-accent", "#a86a3c");
        return {
            darkMode: root.getAttribute("data-dk-theme") === "dark",
            background: plate,
            fontFamily: colour("--dk-sans", "system-ui, sans-serif"),
            fontSize: "15px",
            primaryColor: node,
            primaryTextColor: text,
            primaryBorderColor: border,
            secondaryColor: plate,
            secondaryTextColor: text,
            secondaryBorderColor: border,
            tertiaryColor: plate,
            tertiaryTextColor: text,
            tertiaryBorderColor: border,
            mainBkg: node,
            nodeBorder: border,
            nodeTextColor: text,
            lineColor: accent,
            arrowheadColor: accent,
            textColor: text,
            titleColor: text,
            edgeLabelBackground: plate,
            clusterBkg: plate,
            clusterBorder: border
        };
    }

    /* The source a diagram was read from, and the image the build drew of
       it, are the two things a drawing replaces: the one the page has is
       hidden while the drawing stands, and comes back if it cannot. */
    function hideOriginal(item: Diagram): void {
        if (item.fallback) {
            item.fallback.hidden = true;
        }
        (item.block || item.pre).hidden = true;
    }

    function showOriginal(item: Diagram): void {
        /* A diagram the build drew an image of keeps the image: the source
           beside it is the page's own, and showing both would say the same
           thing twice. */
        if (item.fallback) {
            item.fallback.hidden = false;
        } else {
            (item.block || item.pre).hidden = false;
        }
    }

    function drawDiagrams(pending: Diagram[]): void {
        var boxes: HTMLDivElement[] = [];
        var restore = function () {
            each(pending, function (item) {
                /* The source and the button that copies it come back
                   together: a diagram that could not be drawn is read. */
                showOriginal(item);
                item.box = null;
            });
            each(boxes, function (box) {
                box.remove();
            });
        };
        var mermaid = window.mermaid;
        if (!mermaid) {
            restore();
            return;
        }
        try {
            mermaid.initialize({
                startOnLoad: false,
                securityLevel: "strict",
                theme: "base",
                themeVariables: diagramTheme(),
                /* A library map is a hundred arrows between forty nodes, and
                   the room the renderer leaves between them is what turns a
                   picture into three screens of it. */
                flowchart: { nodeSpacing: 24, rankSpacing: 48, padding: 8 }
            });
        } catch (error) {
            restore();
            return;
        }
        each(pending, function (item) {
            var box = document.createElement("div");
            box.className = "mermaid dk-diagram";
            if (item.source.indexOf("%% dokgen-map") !== -1) {
                box.className += " dk-map";
            }
            box.textContent = item.source;
            /* The drawing takes the place of the source it was read from,
               and the button that copied that source moves into the
               drawing's own row of tools rather than being left behind.  A
               chapter that drew an image of the diagram keeps its source in
               a block of its own, which carries no button, so one is made
               here: the reader still wants the source of a drawing. */
            var anchor = item.block || item.pre;
            anchor.parentNode!.insertBefore(box, anchor.nextSibling);
            var copy = anchor.querySelector(".dk-code-copy") as HTMLElement | null;
            if (!copy) {
                copy = copyButton("Copy this diagram's source", item.source);
            }
            keptCopies.set(box, copy);
            hideOriginal(item);
            item.box = box;
            boxes.push(box);
        });
        var drawing;
        try {
            drawing = mermaid.run({ nodes: boxes });
        } catch (error) {
            restore();
            return;
        }
        if (drawing && drawing.then) {
            drawing.then(function () {
                each(boxes, decorateDiagram);
            }, restore);
        } else {
            each(boxes, decorateDiagram);
        }
    }

    /* A page of a hundred definitions carries as many diagrams, and a
       renderer that lays all of them out before the first one is read is a
       page that freezes for seconds for pictures nobody has scrolled to.
       So a diagram is drawn when it comes near the reader: the ones below
       the page are still source until they are a screen away. */
    function renderDiagrams(): void {
        var pending: Diagram[] = [];
        each(document.querySelectorAll("pre"), function (pre) {
            var source = diagramSource(pre);
            if (source) {
                pending.push({
                    pre: pre,
                    block: pre.closest("div.example") as HTMLElement | null,
                    /* The image the build drew of the same diagram stands
                       just before its source, in a plate of its own; it is
                       what a reader whose browser runs no script keeps. */
                    fallback: diagramFallback(pre),
                    source: source,
                    box: null
                });
            }
        });
        if (!pending.length) {
            return;
        }
        drawnDiagrams = pending;
        var waiting = pending;

        var draw = function (items: Diagram[]): void {
            if (items.length) {
                loadMermaid(function () {
                    drawDiagrams(items);
                });
            }
        };

        /* What is near enough to be drawn, measured rather than trusted to
           a notification: a reader who arrives on a link, or whose browser
           reports an intersection a frame later, still gets the picture in
           front of them. */
        var take = function (): void {
            if (!waiting.length) {
                return;
            }
            var reach = (window.innerHeight || 800) + 600;
            var due: Diagram[] = [];
            var rest: Diagram[] = [];
            each(waiting, function (item) {
                var box = item.pre.getBoundingClientRect();
                if (box.top < reach && box.bottom > -200) {
                    due.push(item);
                } else {
                    rest.push(item);
                }
            });
            waiting = rest;
            draw(due);
        };

        if (!window.IntersectionObserver) {
            draw(pending);
            return;
        }
        var observer = new window.IntersectionObserver(function () {
            take();
        }, { rootMargin: "600px 0px" });
        each(pending, function (item) {
            observer.observe(item.pre);
        });
        take();
        /* Web fonts and the page's own layout land after the first paint
           and move what is in view with them. */
        window.addEventListener("load", take);
    }

    /* A theme change re-initializes the renderer and draws the same sources
       again, so the diagrams are made of the new palette rather than left in
       the old one's colours.  Only the ones already on the page are drawn
       again: the rest are still source, and each waits for the reader. */
    function redrawDiagrams(): void {
        if (!drawnDiagrams.length || !window.mermaid) {
            return;
        }
        var shown = drawnDiagrams.filter(function (item) {
            return item.box !== null;
        });
        if (!shown.length) {
            return;
        }
        /* What the drawing replaced stays hidden: the one that follows
           stands where it stood, and the image or the source beside it is
           not shown between the two. */
        each(shown, function (item) {
            if (item.box && item.box.parentNode) {
                item.box.parentNode.removeChild(item.box);
            }
            item.box = null;
        });
        drawDiagrams(shown);
    }

    /* --- a diagram the reader can move through ------------------------ */

    /* A graph of a whole library is wider than any page, and even a small
       one hides where an arrow goes as soon as the pointer is over it.  A
       diagram is therefore given the three things a picture cannot do: a
       zoom that keeps its labels the reader's own size, a chip per kind of
       arrow so one direction of a dependency can be read alone, and a
       light that follows the node under the pointer -- or the one a reader
       clicked, which stays lit -- taking the arrows that touch it with it.
       The chapter lists the modules under its graph, so none of this is
       the only way into a node. */

    var EDGE_KIND: Record<string, string> = {
        solid: "Draws on",
        dotted: "Drawn on by",
        dashed: "Dashed"
    };

    /* The diagrams on the page, so Escape is heard once for all of them
       rather than once per diagram. */
    var liveViews: DiagramView[] = [];
    var escapeWired: boolean = false;

    /* mermaid names a node `flowchart-m0-0' under whatever id the svg
       carries, and an edge `L_<from>_<to>_<n>'. */
    function nodeKeyOf(element: Element): string | null {
        var id = element.getAttribute("id") || "";
        var at = id.lastIndexOf("flowchart-");
        return at === -1 ? null : id.slice(at + 10).replace(/-\d+$/, "");
    }

    function edgeEndsOf(edge: Element): [string, string] | null {
        /* The renderer names an edge in its id, and in a data-id when it
           writes one. */
        var name = edge.getAttribute("data-id") || edge.getAttribute("id") || "";
        var parts = String(name).split("_");
        /* shortcut: a node id with an underscore in it reads as two, which
           the ids this chapter writes (`m0', `m1') never have; give them
           one and this reads the graph from the source instead. */
        return parts[0] === "L" && parts.length >= 4
            ? [parts[1], parts[parts.length - 2]]
            : null;
    }

    /* The dotted edge of a dependency graph also carries mermaid's solid
       pattern class, so the one that draws the line is looked at first. */
    function edgeKindOf(edge: Element): string | null {
        if (edge.classList.contains("edge-pattern-dotted")) {
            return "dotted";
        }
        if (edge.classList.contains("edge-pattern-dashed")) {
            return "dashed";
        }
        return edge.classList.contains("edge-pattern-solid") ? "solid" : null;
    }

    function toolButton(label: string, description: string,
                         className: string): HTMLButtonElement {
        var button = document.createElement("button");
        button.type = "button";
        button.className = className;
        button.textContent = label;
        button.title = description;
        button.setAttribute("aria-label", description);
        return button;
    }

    /* The stage every drawing is moved in, whether it is an svg a renderer
       wrote or the image a build drew: the plate keeps its size, the
       drawing scrolls and zooms inside it, and a drag moves the drawing
       under the pointer.  A drawing that keeps its own size at 100% names
       it in HOME, and the rest fit the plate.  Returns the zoom's own
       group for the plate's row of tools, and whether the last pointer
       gesture was a pan. */
    function wireStage(plate: HTMLElement, drawing: HTMLElement | SVGElement,
                       home?: number): Stage {
        var stage = document.createElement("div");
        stage.className = "dk-diagram-stage";
        drawing.parentNode!.insertBefore(stage, drawing);
        stage.appendChild(drawing);

        /* The size the renderer drew, measured before anything is fitted:
           it is what `100%' means, and what the zoom is a fraction of.  A
           mermaid svg carries its own size in its viewBox and lays itself
           out at the width of its box, so the viewBox is the only width
           that is the drawing's own. */
        var base = home
            || drawing.getBoundingClientRect().width
            || (drawing as HTMLImageElement).naturalWidth
            || 0;

        var out = toolButton("−", "Zoom out of this diagram", "dk-zoom-button");
        var level = toolButton("100%", "Back to the size the diagram was drawn at",
                               "dk-zoom-level");
        var into = toolButton("+", "Zoom into this diagram", "dk-zoom-button");
        /* A graph of a whole library is drawn far wider than the page, and
           at its own size it is a shape to scroll rather than to see.  One
           button is the whole picture, and the zoom is how a reader goes
           back in. */
        var fit = toolButton("fit", "Fit this diagram to the page",
                             "dk-zoom-button dk-zoom-fit");

        var group = document.createElement("div");
        group.className = "dk-zoom";
        group.setAttribute("role", "group");
        group.setAttribute("aria-label", "Zoom this diagram");
        group.appendChild(out);
        group.appendChild(level);
        group.appendChild(into);
        group.appendChild(fit);

        function say(percent: number): void {
            level.textContent = Math.round(percent) + "%";
        }

        function zoomDiagram(factor: number): void {
            var current = drawing.getBoundingClientRect().width;
            if (!current || !base) {
                return;
            }
            /* A quarter to four times the size the diagram was drawn at:
               past either end its labels are a blur or a single node. */
            var next = Math.min(Math.max(current * factor, base * 0.25), base * 4);
            var room = stage.getBoundingClientRect();
            var middle = (stage.scrollLeft + room.width / 2) / current;
            drawing.style.maxWidth = "none";
            drawing.style.width = Math.round(next) + "px";
            stage.scrollLeft = middle * next - room.width / 2;
            say((next / base) * 100);
        }

        function reset(): void {
            drawing.style.maxWidth = home ? "none" : "";
            drawing.style.width = home ? Math.round(base) + "px" : "";
            stage.scrollLeft = 0;
            stage.scrollTop = 0;
            say(100);
        }

        out.addEventListener("click", function () {
            zoomDiagram(1 / 1.25);
        });
        into.addEventListener("click", function () {
            zoomDiagram(1.25);
        });
        level.addEventListener("click", reset);

        function fitToRoom(): void {
            var room = stage.clientWidth - 2;
            if (!room || !base) {
                return;
            }
            drawing.style.maxWidth = "none";
            drawing.style.width = Math.round(room) + "px";
            stage.scrollLeft = 0;
            stage.scrollTop = 0;
            say((room / base) * 100);
        }

        fit.addEventListener("click", fitToRoom);
        /* The map opens as the whole picture.  A shape of two thousand by
           three thousand pixels, shown at its own size, is a corner of
           arrows and nothing else: the reader wants the shape first, and
           `100%' is the way in to the detail. */
        if (home) {
            fitToRoom();
        }
        /* A trackpad pinch arrives as a wheel with the modifier the browser
           puts on it; a plain wheel is the reader scrolling the page. */
        stage.addEventListener("wheel", function (event) {
            if (!event.ctrlKey && !event.metaKey) {
                return;
            }
            event.preventDefault();
            zoomDiagram(event.deltaY < 0 ? 1.15 : 1 / 1.15);
        }, { passive: false });

        /* A drawing larger than its stage is dragged: the pointer moves the
           scroll, which is the only pan a reader needs. */
        var view: Stage = { dragged: false, stage: stage, group: group };
        var drag: { x: number; y: number; left: number; top: number } | null = null;
        stage.addEventListener("pointerdown", function (event) {
            if (event.button !== 0) {
                return;
            }
            view.dragged = false;
            drag = { x: event.clientX, y: event.clientY,
                     left: stage.scrollLeft, top: stage.scrollTop };
        });
        stage.addEventListener("pointermove", function (event) {
            if (!drag) {
                return;
            }
            var dx = event.clientX - drag.x;
            var dy = event.clientY - drag.y;
            if (!view.dragged && Math.abs(dx) + Math.abs(dy) < 4) {
                return;
            }
            view.dragged = true;
            stage.classList.add("dk-panning");
            stage.scrollLeft = drag.left - dx;
            stage.scrollTop = drag.top - dy;
        });
        function release(): void {
            drag = null;
            stage.classList.remove("dk-panning");
        }
        stage.addEventListener("pointerup", release);
        stage.addEventListener("pointerleave", release);

        return view;
    }

    function toolsRow(layers: HTMLElement | null,
                      group: HTMLElement): HTMLDivElement {
        var tools = document.createElement("div");
        tools.className = "dk-diagram-tools";
        if (layers) {
            tools.appendChild(layers);
        }
        tools.appendChild(group);
        return tools;
    }

    function decorateDiagram(box: HTMLElement): void {
        var svg = box.querySelector("svg");
        if (!svg || box.getAttribute("data-dk-wired") === "yes") {
            return;
        }
        box.setAttribute("data-dk-wired", "yes");
        /* A map keeps the size its layout gave it, because shrunk to the
           page its labels are a smear; the zoom and the drag are how the
           rest of it is read. */
        var home = box.classList.contains("dk-map") && svg.viewBox
            ? svg.viewBox.baseVal.width
            : 0;
        var pan = wireStage(box, svg, home);

        /* What is lit: the node and the arrows that touch it, and the nodes
           at their other end.  One function, so the pointer, a click and
           the key that clears it cannot disagree. */
        var nodes: Record<string, { element: Element; edges: Element[];
                                     near: Element[] }> = {};
        each(svg.querySelectorAll("g.node"), function (element) {
            var key = nodeKeyOf(element);
            if (key) {
                nodes[key] = { element: element, edges: [], near: [] };
            }
        });
        var edges: { element: Element; kind: string | null }[] = [];
        var kinds: string[] = [];
        each(svg.querySelectorAll("path.flowchart-link"), function (element) {
            var kind = edgeKindOf(element);
            var ends = edgeEndsOf(element);
            edges.push({ element: element, kind: kind });
            if (kind && kinds.indexOf(kind) === -1) {
                kinds.push(kind);
            }
            each(ends || [], function (key, side) {
                var node = nodes[key];
                if (!node) {
                    return;
                }
                node.edges.push(element);
                var other = nodes[ends![1 - side]];
                if (other && other !== node) {
                    node.near.push(other.element);
                }
            });
        });

        function clearHot(): void {
            each(svg!.querySelectorAll(".dk-hot"), function (element) {
                element.classList.remove("dk-hot");
            });
            svg!.classList.remove("dk-lit");
        }

        function light(key: string | null): void {
            clearHot();
            var node = key && nodes[key];
            if (!node) {
                return;
            }
            node.element.classList.add("dk-hot");
            each(node.near, function (element) {
                element.classList.add("dk-hot");
            });
            each(node.edges, function (element) {
                element.classList.add("dk-hot");
            });
            svg!.classList.add("dk-lit");
        }

        var view: DiagramView = {
            selected: null,
            svg: svg,
            clear: function () {
                view.selected = null;
                clearHot();
            }
        };

        each(svg.querySelectorAll("g.node"), function (element) {
            var key = nodeKeyOf(element);
            if (!key) {
                return;
            }
            element.addEventListener("pointerenter", function () {
                if (!view.selected) {
                    light(key);
                }
            });
            element.addEventListener("pointerleave", function () {
                if (!view.selected) {
                    light(null);
                }
            });
        });
        /* A click keeps one node lit with the rest of the graph back; the
           same node again, a click on the plate, or Escape lets it go.  A
           drag across a node is a pan, not a choice. */
        svg.addEventListener("click", function (event) {
            if (pan.dragged) {
                pan.dragged = false;
                return;
            }
            var origin = event.target as Element | null;
            var node = origin && origin.closest ? origin.closest("g.node") : null;
            var key = node ? nodeKeyOf(node) : null;
            view.selected = key && view.selected !== key ? key : null;
            light(view.selected);
        });
        /* A diagram the page no longer holds is no longer watched. */
        liveViews = liveViews.filter(function (live) {
            return live.svg.isConnected;
        });
        liveViews.push(view);
        if (!escapeWired) {
            escapeWired = true;
            document.addEventListener("keydown", function (event) {
                if (event.key !== "Escape") {
                    return;
                }
                each(liveViews, function (live) {
                    live.clear();
                });
            });
        }

        /* One chip per kind of arrow, and only when there is more than one
           to choose between. */
        var layers = document.createElement("div");
        layers.className = "dk-layers";
        if (kinds.length > 1) {
            each(kinds, function (kind) {
                var label = EDGE_KIND[kind] || kind;
                var chip = toolButton(label, "Show the arrows that mean "
                                      + label.toLowerCase(), "dk-layer");
                chip.setAttribute("aria-pressed", "true");
                chip.addEventListener("click", function () {
                    var on = chip.getAttribute("aria-pressed") !== "true";
                    chip.setAttribute("aria-pressed", on ? "true" : "false");
                    each(edges, function (edge) {
                        if (edge.kind === kind) {
                            (edge.element as SVGElement).style.display = on ? "" : "none";
                        }
                    });
                });
                layers.appendChild(chip);
            });
        }
        var tools = toolsRow(layers, pan.group);
        var kept = keptCopies.get(box);
        if (kept) {
            tools.insertBefore(kept, tools.firstChild);
        }
        box.appendChild(tools);
    }

    /* An image the build drew has no nodes to light and no layers to
       choose: it gets the stage and the zoom, which is what a map too wide
       for the page needs to be read at all. */
    function decorateImage(image: HTMLImageElement): void {
        if (image.getAttribute("data-dk-wired") === "yes") {
            return;
        }
        image.setAttribute("data-dk-wired", "yes");
        var holder = image.parentNode as HTMLElement;
        var plate = document.createElement("div");
        plate.className = "dk-diagram";
        if (holder.tagName === "P" && !(holder.textContent || "").trim()) {
            holder.parentNode!.insertBefore(plate, holder);
            holder.parentNode!.removeChild(holder);
        } else {
            holder.insertBefore(plate, image);
        }
        plate.appendChild(image);
        plate.appendChild(toolsRow(null, wireStage(plate, image).group));
    }

    function decorateDiagrams(): void {
        each(document.querySelectorAll<HTMLImageElement>("img.image"), decorateImage);
    }

    /* --- start -------------------------------------------------------- */

    applyTheme(savedTheme() || systemTheme(), false);
    followSystemTheme();
    retitle();
    addCopyButtons();
    addSourcePanels();
    addExampleCopies();
    buildOutlines();
    /* The images the build drew are plated before the sources are read:
       each one is what its diagram falls back to, and the plate is what a
       drawing hides. */
    decorateDiagrams();
    renderDiagrams();

    var index = buildIndex();
    if (index) {
        body.classList.add("dk-has-index");
        /* A split manual links between pages in its navigation rows; a
           single-page manual repeats links to itself before every
           section, and the index already offers those. */
        if (!document.querySelector(".nav-panel a[href$='.html']")) {
            body.classList.add("dk-flat");
        } else {
            /* On a split manual the box searches further than this page,
               and there is nothing else that says so.  The words are short
               on purpose: the index is seventeen rems wide, and a
               placeholder that is cut in half reads as a broken box. */
            index.filter.placeholder = "Search the manual (/)";
            index.filter.setAttribute("aria-label",
                "Search this page and the rest of the manual; press / to reach this box");
        }
        var chrome = buildBar(index);
        var scrim = wireDrawer(chrome, index);
        var skip = buildSkip();
        var keys = buildKeys();
        body.insertBefore(index.nav, body.firstChild);
        body.insertBefore(scrim, index.nav);
        body.insertBefore(chrome.bar, scrim);
        if (skip) {
            body.insertBefore(skip, chrome.bar);
        }
        body.appendChild(keys);
        /* The index was built before the bar existed; measuring now that
           both are in the page marks the reader's place on arrival. */
        index.remeasure();
        window.dispatchEvent(new Event("scroll"));
        wireKeys(index.entries);
        wireTrail();
    }
}());
