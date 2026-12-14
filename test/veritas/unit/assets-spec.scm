;; guile-dokgen --- test: veritas/unit/assets-spec
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

#| The two files a chapter is read with: the stylesheet that turns what texi2any
emits into a page of reference documentation, and the script that builds the
index, the source panels and the diagrams, both written beside the chapter.

They are strings the module owns, so a selector a feature hangs on can leave
them in silence: nothing raises, and a reader meets a page without the feature.
What is checked is that every feature still names the selector it depends on,
and that what lands beside the chapter is the module's own text rather than
something read off the tree. |#

(define-module (veritas unit assets-spec)
  #:use-module (dokgen assets)
  #:use-module (ice-9 format)
  #:use-module (ice-9 textual-ports)
  #:use-module (veritas all))


;;; CONSTANTS

;; A destination of its own, so that a run never writes into the tree.
(define TEST_DIR (format #f "/tmp/dokgen-assets-~a" (getpid)))


;;; HELPERS

(define (asset-text name)
  "Return the text of the asset NAME written beside the chapter."
  (call-with-input-file (format #f "~a/~a" TEST_DIR name) get-string-all))


;;; SUITES

(define stylesheet-suite
  (suite "The stylesheet a chapter is read with"
         (test "each definition is a card a reader reads one at a time"
               (assert-contains #:expect STYLESHEET
                                #:got "dl.def-block"))
         (test "the page follows the reader's own choice of light or dark"
               (assert-contains #:expect STYLESHEET
                                #:got "prefers-color-scheme"))
         (test "a printed page is left as a page and not as a screen"
               (assert-contains #:expect STYLESHEET
                                #:got "@media print"))
         (test "a narrow page keeps the index in a drawer"
               (assert-contains #:expect STYLESHEET
                                #:got "translateX(-103%)"))
         (test "a single-page manual drops the body's table of contents"
               (assert-contains #:expect STYLESHEET
                                #:got ".region-contents#SEC_Contents"))
         (test "a definition opens the source it is read from"
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-source"
                                #:name "the panel the source is folded into")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-tok-keyword"
                                #:name "the colour the source is read in"))
         (test "the surfaces that sit over the page are blurred"
               (assert-contains #:expect STYLESHEET
                                #:got "backdrop-filter"))
         (test "a module's overview is an outline a reader can scan"
               (assert-contains #:expect STYLESHEET
                                #:got "ul.dk-outline"
                                #:name "the rows the overview is read in"))
         (test "the code a definition carries can be copied"
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-code-copy"
                                #:name "the button beside a block of code"))
         ;; A diagram the build drew an image of carries its source for the
         ;; page to draw in the page's palette.  The source stands hidden, so
         ;; the image is what a reader whose browser runs no script sees, and
         ;; the code a docstring quotes keeps showing.
         (test "the source a page draws stands hidden beside the image of it"
               (assert-contains #:expect STYLESHEET
                                #:got "img.image + pre.verbatim"
                                #:name "only the source that follows an image"))
         ;; The plate sets a `display' of the stylesheet's own, which beats
         ;; the browser's rule for the attribute: without this one the image
         ;; the build drew stays beside the drawing that replaced it.
         (test "the plate a drawing replaces is hidden by the attribute"
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-diagram[hidden]"
                                #:name "the attribute the script sets"))
         (test "a long page says how far the reader has read"
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-progress"))))


(define script-suite
  (suite "The script a chapter is read with"
         (test "the index holds the definitions by the id their anchors carry"
               (assert-contains #:expect SCRIPT
                                #:got "def-block"))
         (test "a definition the build did not label is still a card"
               (assert-contains #:expect SCRIPT
                                #:got "classList.add(\"def-block\")"
                                #:name "the card class is put back"))
         (test "a diagram the renderer left as source is drawn"
               (assert-contains #:expect SCRIPT
                                #:got "dokgen-mermaid.js"
                                #:name "the bundled renderer is loaded")
               (assert-contains #:expect SCRIPT
                                #:got "dk-diagram"
                                #:name "the diagram gets a plate of its own"))
         (test "the index opens and folds every group with a drawn icon"
               (assert-contains #:expect SCRIPT
                                #:got "dk-glyph"
                                #:name "the pair is drawn, not typed")
               (assert-false (string-contains SCRIPT "⊞")
                             #:name "the boxed plus is gone")
               (assert-false (string-contains SCRIPT "⊟")
                             #:name "and the boxed minus with it")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-glyph"
                                #:name "the stroke a drawn icon is read with")
               (assert-contains #:expect STYLESHEET
                                #:got "border-right: 1.6px solid currentColor"
                                #:name "and a chevron drawn the same way"))
         (test "the index takes the place of the body's table of contents"
               (assert-contains #:expect SCRIPT
                                #:got "ul.mini-toc"
                                #:name "the body's own list is the one folded")
               (assert-contains #:expect SCRIPT
                                #:got "dk-has-index"
                                #:name "the page says the index is up"))
         (test "a page that holds its own sections is read as a tree of its headings"
               (assert-contains #:expect SCRIPT
                                #:got "h2.chapter"
                                #:name "the chapters are the top of the tree")
               (assert-contains #:expect SCRIPT
                                #:got "subsection-level-extent"
                                #:name "the page's own sections decide the rest"))
         (test "a definition that matches the filter keeps the path to it"
               (assert-contains #:expect SCRIPT
                                #:got "group.parent.li.hidden"))
         (test "a name is found by the initials of its words"
               (assert-contains #:expect SCRIPT
                                #:got "function subsequence"
                                #:name "a filter that does not need every letter")
               (assert-contains #:expect SCRIPT
                                #:got "visible + \" of \""
                                #:name "the index says how much of it matched"))
         (test "a diagram is drawn in the page's own colours"
               (assert-contains #:expect SCRIPT
                                #:got "themeVariables"
                                #:name "mermaid is given variables, not a stock theme")
               (assert-contains #:expect SCRIPT
                                #:got "function diagramTheme"
                                #:name "one place decides what a diagram is made of")
               (assert-contains #:expect SCRIPT
                                #:got "\"--dk-accent\""
                                #:name "the colours are read from the stylesheet"))
         (test "a diagram follows the page between light and dark"
               (assert-contains #:expect SCRIPT
                                #:got "function redrawDiagrams"
                                #:name "the toggle draws what it drew again")
               (assert-contains #:expect SCRIPT
                                #:got "redrawDiagrams();"
                                #:name "the theme button calls it"))
         (test "the page follows the system until the reader chooses a theme"
               (assert-contains #:expect SCRIPT
                                #:got "function savedTheme"
                                #:name "only a choice the reader made is read back")
               (assert-contains #:expect SCRIPT
                                #:got "function followSystemTheme"
                                #:name "a change while the page is open is heard")
               (assert-contains #:expect SCRIPT
                                #:got "addEventListener(\"change\""
                                #:name "on the colour scheme the system reports")
               (assert-contains #:expect SCRIPT
                                #:got "applyTheme(theme, chosen)"
                                #:name "starting on a theme is told apart from choosing one")
               (assert-contains #:expect SCRIPT
                                #:got "\", true)"
                                #:name "the button remembers the reader's choice"))
         (test "the plate under a diagram is a surface, not a sheet of white"
               (assert-contains #:expect STYLESHEET
                                #:got "background: var(--dk-card);"
                                #:name "it is the page's card colour")
               (assert-false (string-contains STYLESHEET
                                              "text-align: center;\n    background: #ffffff;")
                             #:name "the old white plate is gone"))
         (test "a diagram is read through a zoom the reader holds"
               (assert-contains #:expect SCRIPT
                                #:got "function zoomDiagram"
                                #:name "one step of the zoom, and the size it stops at")
               (assert-contains #:expect SCRIPT
                                #:got "dk-zoom-level"
                                #:name "the button that prints the size and resets it")
               (assert-contains #:expect SCRIPT
                                #:got "\"wheel\""
                                #:name "a trackpad pinch zooms the diagram too")
               (assert-contains #:expect SCRIPT
                                #:got "dk-diagram-stage"
                                #:name "the drawing keeps a scroll of its own")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-diagram-stage"
                                #:name "and the stylesheet gives it one")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-zoom-button"
                                #:name "the pair of buttons beside the size"))
         (test "a diagram shows one kind of arrow at a time"
               (assert-contains #:expect SCRIPT
                                #:got "edge-pattern-dotted"
                                #:name "the dotted arrows are told apart")
               (assert-contains #:expect SCRIPT
                                #:got "dk-layer"
                                #:name "a chip turns that layer off and on")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-layer"
                                #:name "and the chip is drawn as one"))
         (test "the node under the pointer lights up with its arrows"
               (assert-contains #:expect SCRIPT
                                #:got "function light"
                                #:name "one place decides what is lit")
               (assert-contains #:expect SCRIPT
                                #:got "dk-hot"
                                #:name "the node and the arrows that touch it")
               (assert-contains #:expect STYLESHEET
                                #:got "svg.dk-lit .node:not(.dk-hot)"
                                #:name "the rest of the graph steps back"))
         (test "a node a reader clicks keeps its light"
               (assert-contains #:expect SCRIPT
                                #:got "view.selected"
                                #:name "the click outlives the pointer leaving")
               (assert-contains #:expect STYLESHEET
                                #:got "path.dk-hot"
                                #:name "an arrow in the light is drawn in the accent"))
         (test "a picture the build drew is zoomed the same way"
               (assert-contains #:expect SCRIPT
                                #:got "function decorateImage"
                                #:name "a drawing that is a picture is moved too")
               (assert-contains #:expect SCRIPT
                                #:got "img.image"
                                #:name "it is found where texi2any writes it")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-diagram-tools"
                                #:name "and it carries the same row of tools"))
         ;; The image is the fallback: the drawing replaces it, and gives it
         ;; back if the renderer cannot draw, so a reader is never left with
         ;; an empty plate.
         (test "the image a page drew over is hidden, and comes back if it cannot draw"
               (assert-contains #:expect SCRIPT
                                #:got "fallback.hidden = true"
                                #:name "the build's image steps back")
               (assert-contains #:expect SCRIPT
                                #:got "fallback.hidden = false"
                                #:name "and returns when the drawing fails")
               (assert-contains #:expect SCRIPT
                                #:got "function diagramFallback"
                                #:name "it is found beside the source it belongs to"))
         (test "the module carries the compiled script, not the source it is written in"
               (assert-contains #:expect SCRIPT
                                #:got "(function () {"
                                #:name "the page gets a script in a closure of its own")
               (assert-false (string-contains SCRIPT "interface ")
                             #:name "no type declaration is shipped")
               (assert-false (string-contains SCRIPT ": string")
                             #:name "and no annotation either"))
         (test "the whole manual is a keystroke from any page"
               (assert-contains #:expect SCRIPT
                                #:got "dokgen-index.json"
                                #:name "one index is written beside the chapter")
               (assert-contains #:expect SCRIPT
                                #:got "Elsewhere in the manual"
                                #:name "the filter says where else to look")
               (assert-contains #:expect SCRIPT
                                #:got "event.key === \"/\""
                                #:name "the filter is one keystroke away")
               (assert-contains #:expect SCRIPT
                                #:got "Search the manual"
                                #:name "the box says what it searches")
               (assert-contains #:expect SCRIPT
                                #:got "press /"
                                #:name "and which key reaches it"))
         (test "the manual's index is asked for once, not once per caption"
               (assert-contains #:expect SCRIPT
                                #:got "manualWaiting"
                                #:name "a page's callers share one request"))
         (test "a module page says where it is and what is next"
               (assert-contains #:expect SCRIPT
                                #:got "dk-trail"
                                #:name "the trail is the script's")
               (assert-contains #:expect SCRIPT
                                #:got "dk-pager"
                                #:name "so is the pair of links")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-pager"
                                #:name "and it has a place in the page"))
         (test "a source panel names the file it came from"
               (assert-contains #:expect SCRIPT
                                #:got "dk-source-file"
                                #:name "the caption belongs to the panel"))
         (test "an anchor is named the way texi2any names it"
               (assert-contains #:expect SCRIPT
                                #:got "function htmlTarget"
                                #:name "one escape for every link the page builds"))
         (test "a map too wide for the page is scrolled, not shrunk"
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-map svg"
                                #:name "the map keeps its own size")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-map .dk-diagram-stage"
                                #:name "and is bounded, so it cannot push the page down")
               (assert-contains #:expect SCRIPT
                                #:got "dk-map"
                                #:name "the script marks the map when it draws it")
               (assert-contains #:expect SCRIPT
                                #:got "fitToRoom"
                                #:name "a map opens as the whole picture, not its corner"))
         (test "a definition is a keypress away"
               (assert-contains #:expect SCRIPT
                                #:got "event.key === \"j\""
                                #:name "j for the next definition")
               (assert-contains #:expect SCRIPT
                                #:got "event.key === \"t\""
                                #:name "t for the top of the page"))
         (test "a definition marked to carry its source opens a panel"
               (assert-contains #:expect SCRIPT
                                #:got "dk-source"
                                #:name "the panel is the script's")
               ;; texi2any writes the underscore of the anchor's name as _005f.
               (assert-contains #:expect SCRIPT
                                #:got "dk_005fsource_005f"
                                #:name "the marker is found by its escaped id"))
         (test "the overview becomes the outline of the module"
               (assert-contains #:expect SCRIPT
                                #:got "dk-outline"
                                #:name "the list is rebuilt as rows"))
         (test "the reader's place is found without measuring every card"
               (assert-contains #:expect SCRIPT
                                #:got "marks[middle].at"
                                #:name "a search over offsets measured once"))
         (test "a block of code can be copied, not only a signature"
               (assert-contains #:expect SCRIPT
                                #:got "Copy the source of this definition"))
         (test "the source a panel reveals is coloured"
               (assert-contains #:expect SCRIPT
                                #:got "dk-tok-"
                                #:name "every token gets a class")
               (assert-contains #:expect SCRIPT
                                #:got "kind = \"comment\""
                                #:name "a comment is told apart")
               ;; The forms a reader looks for first.
               (assert-contains #:expect SCRIPT
                                #:got "define-record-type"
                                #:name "the forms that matter are named"))))


(define long-page-suite
  (suite "A long page is read, not drawn all at once"
         (test "a diagram is drawn when it comes near the reader"
               (assert-contains #:expect SCRIPT
                                #:got "IntersectionObserver"
                                #:name "the page watches what approaches")
               (assert-contains #:expect SCRIPT
                                #:got "rootMargin"
                                #:name "and draws it a little before it arrives"))
         (test "the source of a definition is coloured when it is opened"
               (assert-contains #:expect SCRIPT
                                #:got "data-dk-coloured"
                                #:name "the panel remembers it has been coloured"))
         (test "the cards below the page are not laid out until they are read"
               (assert-contains #:expect STYLESHEET
                                #:got "content-visibility: auto"
                                #:name "a card off the page costs no layout")
               (assert-contains #:expect STYLESHEET
                                #:got "contain-intrinsic-size"
                                #:name "and still takes up the room it needs"))
         (test "the index reads a name on one line"
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-def-link .dk-kind"
                                #:name "the kind is a chip beside the name")
               (assert-contains #:expect SCRIPT
                                #:got "function shortKind"
                                #:name "and it is the short word for it"))
         (test "a group counts every name under it"
               (assert-contains #:expect SCRIPT
                                #:got "function deepCount"
                                #:name "a module says how many names it holds"))
         (test "the bar says which module is being read"
               (assert-contains #:expect SCRIPT
                                #:got "dk-crumb"
                                #:name "the trail is in the bar")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-crumb"
                                #:name "and it has a place there"))
         (test "the keys the page answers to are listed"
               (assert-contains #:expect SCRIPT
                                #:got "dk-keys"
                                #:name "a reader can ask what the page answers to")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-keys"
                                #:name "the list has a place in the page"))
         (test "a definition can be pointed at, not only copied"
               (assert-contains #:expect SCRIPT
                                #:got "dk-permalink"
                                #:name "the card carries the link")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-permalink"
                                #:name "and the link has a shape"))
         (test "the page names itself after the manual, when it holds one"
               (assert-contains #:expect SCRIPT
                                #:got "function manualTitle"
                                #:name "the manual's title is read before a chapter's")
               ;; A manual of one chapter is one page in practice, and the
               ;; name the site was given is the top node's heading: read the
               ;; chapter instead and `--title' is silently replaced.
               (assert-contains #:expect SCRIPT
                                #:got "h1.top"
                                #:name "a manual of one chapter is named by its top node"))
         (test "a group with nothing under it shows no count"
               (assert-contains #:expect SCRIPT
                                #:got "if (!total)"
                                #:name "a zero is not a count"))
         (test "a filtered index gives the room to the name"
               (assert-contains #:expect SCRIPT
                                #:got "dk-filtering"
                                #:name "the page says a filter is on")
               (assert-contains #:expect STYLESHEET
                                #:got "body.dk-filtering"
                                #:name "and the tree tightens for it"))
         (test "a drawing can be fitted to the page"
               (assert-contains #:expect SCRIPT
                                #:got "Fit this diagram"
                                #:name "one button is the whole picture")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-zoom-fit"
                                #:name "and it sits with the zoom"))
         (test "a drawing keeps the button that copies its source"
               (assert-contains #:expect SCRIPT
                                #:got "keptCopies"
                                #:name "the button the source carried moves with the drawing")
               (assert-contains #:expect STYLESHEET
                                #:got ".dk-diagram-tools .dk-code-copy"
                                #:name "and the tools row lays it out"))))


(define write-assets-suite
  (suite "Writing the assets beside the chapter"
         #:before-all (lambda (vc)
                        (write-assets! TEST_DIR))
         #:after-all (lambda (vc)
                       (false-if-exception (system* "rm" "-rf" TEST_DIR)))
         (test "the stylesheet lands beside the chapter"
               (assert-true (file-exists?
                             (format #f "~a/dokgen.css" TEST_DIR))))
         (test "the script lands beside it too"
               (assert-true (file-exists?
                             (format #f "~a/dokgen.js" TEST_DIR))))
         (test "the bundled renderer is copied beside them"
               (assert-true (file-exists?
                             (format #f "~a/dokgen-mermaid.js" TEST_DIR))))
         (test "the files hold what the module says, not what the tree holds"
               (assert-equal #:expect STYLESHEET
                             #:got (asset-text "dokgen.css")
                             #:name "the stylesheet written is the module's")
               (assert-equal #:expect SCRIPT
                             #:got (asset-text "dokgen.js")
                             #:name "the script written is the module's"))))


(define (spec)
  (veritas-run stylesheet-suite
               script-suite
               long-page-suite
               write-assets-suite))
