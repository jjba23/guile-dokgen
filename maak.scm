;; guile-dokgen --- API documentation for GNU Guile Scheme projects.
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:
;;
;; This is guile-dokgen's Maak file, and it follows the two rules the other
;; Maak files in the collection follow.
;;
;; The *exports* are the task list.  Maak runs every procedure a file defines
;; when the file declares no exports, and only the exported ones when it does,
;; so the helpers below stay helpers and `maak' lists the commands rather than
;; the plumbing.
;;
;; Every task runs inside `guix time-machine -C channels.scm -- shell -m
;; manifest.scm', through `time-machine-manifest-shell': the Guix revision is
;; pinned, so a task means the same thing on every machine and a year from now.
;; That procedure joins its words into one command line, so anything that must
;; survive as one word -- a Scheme expression, a script -- is quoted with
;; `shell-quote'.

(define-module (maak)
  #:declarative? #t
  #:use-module (maak maak)
  #:use-module ((ice-9 rdelim) #:select (read-line))
  ;; `git' is the command, and the prefix says so at every call site.
  #:use-module ((maak git) #:prefix git:)
  #:use-module (ice-9 format)
  #:use-module (ice-9 regex)
  #:use-module (ice-9 string-fun)
  #:use-module (ice-9 textual-ports)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-13)
  #:export (agents assets assets-check check clean default demo deploy docs
            docs-check help install manual repl stats test uninstall version
            version-check sync-version release))

;; ====== Maak file constants ======

;; The stylesheet the HTML manual is rendered with: the jointhefreeworld one,
;; so the manual looks like the rest of the collection.
(define manual-css-url
  "https://jointhefreeworld.org/static/css/jointhefreeworld.css")

(define manual-dist
  "reports/manual")

;; Where the project page is published.  jointhefreeworld.org serves
;; /srv/http/<name> as https://<name>/, and the collection's projects live in
;; a directory each, so publishing the page is putting a directory there.
(define deploy-directory
  "/srv/http/jointhefreeworld.org/dokgen")

;; ====== Maak file helpers ======

(define (run-script script)
  "Run SCRIPT with `sh -c' inside the manifest shell.

The shell is handed the script as one word, so the script keeps its pipes, its
`;' and its quoting instead of being split on them."
  (time-machine-manifest-shell (list "sh" "-c" (shell-quote script))
                               #:verbose? #t))

;; ====== The script a chapter is read with ======

;; The behaviour of a page is written in TypeScript, in SCRIPT-SOURCE, and
;; compiled to the JavaScript the chapter is read with.  The compiler is the
;; one on the PATH: a machine without it keeps the compiled script the module
;; already carries, which is the trade a build with no renderer makes for a
;; diagram's image.  The compiled script is not committed: the module carries
;; it as a string, and `maak assets' is what folds it there.

(define script-source "src/dokgen/dokgen.ts")

;; Where the compiler writes, under the directory a build already owns.
(define script-output "reports/dokgen.js")

;; The ends of the string the assets module carries the script in.
(define script-open "(define SCRIPT\n  \"")
(define script-close "\")\n\n\n;;; PROCEDURES")

(define (script-compile!)
  "Compile SCRIPT-SOURCE into SCRIPT-OUTPUT, or return #f without a compiler.

A type error fails the compile, so a task that folds what it wrote fails too:
what lands beside the chapter is a script that type-checks or nothing."
  (if (command-exists? "tsc")
      (begin
        (run (list "tsc" "-p" "tsconfig.json") #:verbose? #t)
        script-output)
      #f))

;; The two files this task reads and writes carry the page's own text, which
;; is not ASCII: a paragraph, an ellipsis, a symbol.  Read and written through
;; the machine's locale, a host without that locale installed turns them into
;; question marks in silence, and the page loses them.  So both ends of the
;; fold say UTF-8 themselves.
(define (read-utf8 path)
  "Return the text of PATH, read as UTF-8 whatever the locale says."
  (call-with-input-file path
    (lambda (port) (get-string-all port))
    #:encoding "UTF-8"))

(define (write-utf8 path text)
  "Write TEXT to PATH as UTF-8, whatever the locale says."
  (call-with-output-file path
    (lambda (port) (display text port))
    #:encoding "UTF-8"))

(define (script-literal js)
  "Return JS as the body of a Guile string literal.

The module carries the script as one string, so a backslash and a double quote
are the only characters that have to be escaped.  The escaping walks the
characters one by one rather than leaving it to a regular expression: a host
whose locale is not installed reads a multi-byte character as several, and a
search that works in positions then escapes the wrong one, which is a page
that loses a quote and keeps the backslash that was meant for it."
  (let [(out (open-output-string))]
    (string-for-each (lambda (character)
                       (when (or (char=? character #\\)
                                 (char=? character #\"))
                         (write-char #\\ out))
                       (write-char character out))
                     js)
    (get-output-string out)))

(define (script-fold text js)
  "Return TEXT, the assets module, with the string it carries the script in.

Returns #f when TEXT holds no SCRIPT this task can find, so a module whose
comment or layout changed is reported rather than silently left stale."
  (let* [(start (string-contains text script-open))]
    (and start
         (let* [(body (+ start (string-length script-open)))
                (end (string-contains text script-close body))]
           (and end
                (string-append (substring text 0 body)
                               (script-literal js)
                               (substring text end)))))))

(define (write-assets!)
  "Write the module's stylesheet and script into manual/api."
  (run-script
   (string-append
    "guile -L ./src -c "
    (shell-quote
     "(use-modules (dokgen assets)) (write-assets! \"manual/api\")"))))

;; ====== Maak file tasks ======

(define (help)
  "Display maak's help screen."
  (time-machine-program-shell (list "maak" "--help")))

(define (default)
  "List the tasks this project defines."
  (list-tasks))

(define (test)
  "Run every spec the test tree holds.

The runner discovers test/veritas/unit, loads each spec in a module of its own
and calls the `spec' it exports; it exits non-zero when one assertion failed,
so a red suite is a red task.  `-L ./test' is what makes a spec's own module
name, and the fixture libraries beside it, resolvable."
  (run-script
   "guile -L ./src -L ./test -c '((@ (veritas runner) run-tests))'"))

(define (check)
  "Compile every source and test module, so a syntax error fails the build.

Each file is compiled on its own, which is what makes one broken file name
itself rather than a pile of them."
  (run-script
   (string-append
    "set -eu\n"
    "find src test -name '*.scm' -print0 "
    "| xargs -0 -n 1 sh -c 'guild compile -L ./src -L ./test -o \"$(mktemp)\" \"$1\"' sh")))

(define (docs)
  "Regenerate the API reference and the statistics, from the sources.

The program documents itself: the reference is not written by hand, and a
procedure that is exported is in it, and the numbers this chapter reports
are the ones its own tree holds.

The diagrams the sources carry are drawn here, by whichever renderer is
installed: `mmdc` for a mermaid diagram, `gnuplot` for a plot.  The images
they write are committed under manual/api/diagrams, so a chapter generated
where no renderer is installed -- the pinned environment has neither --
points at the images already there, and both builds write the same
reference.  That is what makes a page carry a drawing instead of the text
that describes one, and what `maak docs-check' reads as a diagram that
changed without its image following."
  (assets)
  (time-machine-manifest-shell
   (list "sh" "bin/dokgen" "api"
         "--destination" "manual/api"
         "./src/dokgen")
   #:verbose? #t)
  (stats))

(define (assets)
  "Compile the TypeScript and fold it into the module the chapter is read from.

The compiler writes the JavaScript to reports/dokgen.js, the string the
assets module carries is replaced by it, and the stylesheet and the script
are written into manual/api.  With no compiler on the PATH the module keeps
the script it already carries -- a checkout where the script was never
edited is a checkout where nothing has to be compiled -- and the files are
written from it all the same, so a build leaves them in step with the
module."
  (let [(compiled (script-compile!))]
    (if compiled
        (let* [(text (read-utf8 "src/dokgen/assets.scm"))
               (folded (script-fold text (read-utf8 compiled)))]
          (cond ((not folded)
                 (task-error "assets: the module carries no SCRIPT this task can find"
                             #:hint "Write the script as (define SCRIPT) between two quotes above ;;; PROCEDURES."))
                ((string=? folded text)
                 (log-info "The module already carries the compiled script."))
                (else
                 (write-utf8 "src/dokgen/assets.scm" folded)
                 (log-info "Wrote the compiled script into src/dokgen/assets.scm."))))
        (log-info "No tsc on the PATH: the module keeps the script it already carries."))
    (write-assets!)))

(define (assets-check)
  "Fail when the module's script is not what the TypeScript compiles to.

The compiled script is a constant of the module rather than a file the module
reads, so nothing raises when the two drift apart: the page simply loses a
feature that was added to the source.  This is the reading half of `maak
assets', and it says nothing where no compiler is installed -- a checkout
that cannot compile cannot compare either."
  (let [(compiled (script-compile!))]
    (if (not compiled)
        (log-info "No tsc on the PATH: the script the module carries is taken as it is.")
        (let* [(text (read-utf8 "src/dokgen/assets.scm"))
               (folded (script-fold text (read-utf8 compiled)))]
          (cond ((not folded)
                 (task-error "assets-check: the module carries no SCRIPT this task can find"
                             #:hint "Write the script as (define SCRIPT) between two quotes above ;;; PROCEDURES."))
                ((string=? folded text)
                 (log-info "The module carries the script ~a compiles to." script-source))
                (else
                 (task-error "assets-check: src/dokgen/assets.scm is not what ~a compiles to"
                             #:args (list script-source)
                             #:hint "Run `maak assets' to compile it again.")))))))

;; ====== The demonstration the README and the page show ======
;;
;; website/img/demo.gif is a recording of the page this program writes, and
;; `maak demo' is what records it: the chapter is generated from the sources,
;; rendered as one page, and photographed in a handful of states -- the index
;; filtering a word at a time, and the keys sheet -- by the browser on the
;; PATH.  ImageMagick scales the frames, gifsicle stitches them with a delay
;; each, and the second picture, the map of a library, is one more photograph
;; cropped.
;;
;; The inputs are fixed: the same states in the same order, the same window,
;; the same delays, the same 900-pixel picture.  The pixels are not: the
;; browser and the fonts on the machine that records are the ones drawn, so
;; two machines write the same recording, not the same bytes.  Nothing here
;; runs inside the pinned shell, because a browser and a GIF encoder are not
;; build tools this project ships -- a machine without them is told which one
;; is missing and keeps the recording the tree already carries, the way a
;; machine without `tsc' keeps the script the module already carries.

(define demo-dist "reports/demo")

;; The page the recording is of: the API chapter, rendered as one page so that
;; the filter has every name to narrow.  A split manual would give the index
;; only the section the reader is on.
(define demo-page "demo.html")
(define demo-chapter "index.texi")

(define demo-frame-width 1280)
(define demo-frame-height 1080)
(define demo-gif-width 900)

;; Where the map card sits in the 1720-pixel photograph the second picture is
;; cut from, as ImageMagick's WxH+X+Y.
(define demo-map-crop "1120x376+190+1262")

;; The states, in the order the recording visits them: a name, what the page
;; does to reach it, and how long the frame is shown, in hundredths of a
;; second.  The last frame is the first one again, so the recording loops
;; without a jump.
(define demo-states
  '(("01-start" "" 150)
    ("02-w"     "w" 50)
    ("03-wr"    "wr" 50)
    ("04-wri"   "wri" 50)
    ("05-writ"  "writ" 200)
    ("06-keys"  "?" 200)
    ("07-end"   "" 150)))

;; What a state does to the page, as the script injected into it.  A state
;; that types reaches the filter the way a reader does: the value and the
;; event the page listens for.
(define (demo-state-script action)
  (cond ((string=? action "")
         "")
        ((string=? action "?")
         "document.dispatchEvent(new KeyboardEvent(\"keydown\",{key:\"?\",bubbles:true}));")
        (else
         (~ "var f=document.querySelector(\".dk-index-filter\"); f.value=\"~a\"; f.dispatchEvent(new Event(\"input\"));"
            action))))

;; How long the page is left alone before it is photographed, in milliseconds:
;; the renderer has to have drawn the map and the script has to have run.  The
;; budget is the virtual time the browser is allowed, which has to outlast
;; both.
(define demo-settle 1300)
(define demo-budget 2200)

;; The programs the recording is made with, and what each is for.
(define demo-tools
  '(("chromium" . "the browser that photographs the page")
    ("magick" . "ImageMagick, which scales the frames")
    ("gifsicle" . "the GIF encoder that stitches them")))

(define (demo-tools!)
  "Fail with the name of each program the recording needs and the machine lacks."
  (let ((missing (filter (lambda (tool) (not (command-exists? (car tool))))
                         demo-tools)))
    (unless (null? missing)
      (task-error "demo: ~a is not on the PATH"
                  #:args (list (string-join (map car missing) ", "))
                  #:hint (~ "~a.  The tree keeps the recording that is committed; install them to make a new one."
                            (string-join (map (lambda (tool)
                                                (~ "~a: ~a" (car tool) (cdr tool)))
                                              missing)
                                         "; "))))))

(define (demo-basename path)
  "Return the name of PATH without its directory."
  (let ((slash (string-rindex path #\/)))
    (if slash (substring path (+ 1 slash)) path)))

(define (demo-chapter!)
  "Write the API chapter of this library into the recording's directory.

The chapter is generated where the recording keeps its files, not in
manual/api: the manual's copy is what `maak docs-check' compares, and a
recording should not be able to change it."
  (run (list "mkdir" "-p" (in-vicinity demo-dist "api")) #:verbose? #t)
  (time-machine-manifest-shell
   (list "sh" "bin/dokgen" "api" "--destination" (in-vicinity demo-dist "api")
         "./src/dokgen")
   #:verbose? #t)
  (for-each (lambda (asset)
              (let ((from (in-vicinity demo-dist (~ "api/~a" asset))))
                (when (file-exists? from)
                  (cp from demo-dist))))
            (list demo-chapter "dokgen.css" "dokgen.js"
                  "dokgen-index.json" "dokgen-mermaid.js"))
  (when (file-exists? (in-vicinity demo-dist "api/diagrams"))
    (run (list "cp" "-r" (in-vicinity demo-dist "api/diagrams") demo-dist)
         #:verbose? #t)))

(define (demo-texinfo)
  "Return a manual of nothing but the API chapter, as Texinfo source.

The chapter is what the recording is about, so the wrapper is the smallest one
that makes it a document: a title, a menu with the chapter in it, and the
chapter.  Node validation is off because the chapter refers to nodes of the
manual it normally sits in."
  (~ "\\input texinfo
@setfilename demo
@settitle Dokgen API
@documentencoding UTF-8

@node Top
@top Dokgen API

@menu
 * API::
@end menu

@include ~a

@bye
"
     demo-chapter))

(define (demo-html!)
  "Render the recording's page, one page, with the assets beside it."
  (write-file (in-vicinity demo-dist "demo.texi") (demo-texinfo))
  (run (list "mkdir" "-p" (in-vicinity demo-dist "html")) #:verbose? #t)
  (time-machine-manifest-shell
   (list "makeinfo" "--html" "--no-split" "--no-validate"
         "-I" demo-dist "-I" (in-vicinity demo-dist "api")
         "-c" (shell-quote
               (string-append
                "EXTRA_HEAD="
                "<link rel=\"stylesheet\" href=\"dokgen.css\">"
                "<script src=\"dokgen.js\" defer></script>"))
         "-o" (in-vicinity demo-dist (~ "html/~a" demo-page))
         (in-vicinity demo-dist "demo.texi"))
   #:verbose? #t)
  (for-each (lambda (asset)
              (let ((from (in-vicinity demo-dist asset)))
                (when (file-exists? from)
                  (cp from (in-vicinity demo-dist "html")))))
            '("dokgen.css" "dokgen.js" "dokgen-index.json" "dokgen-mermaid.js"))
  (when (file-exists? (in-vicinity demo-dist "diagrams"))
    (run (list "cp" "-r" (in-vicinity demo-dist "diagrams")
               (in-vicinity demo-dist "html"))
         #:verbose? #t)))

(define (demo-state-page! name script)
  "Write the page of state NAME, with SCRIPT run once the page has settled."
  (let ((page (read-file (in-vicinity demo-dist (~ "html/~a" demo-page))))
        (target (in-vicinity demo-dist (~ "~a.html" name))))
    (write-file
     target
     (regexp-substitute/global
      #f "</body>" page 'pre
      (~ "<script>addEventListener(\"load\",function(){setTimeout(function(){~a},~a);});</script></body>"
         script demo-settle)
      'post))
    target))

(define (demo-frame! name script)
  "Photograph the page of state NAME and return the frame's path."
  (let ((frame (in-vicinity demo-dist (~ "~a.png" name)))
        (page (demo-state-page! name script)))
    (run (list "chromium" "--headless" "--disable-gpu" "--no-sandbox"
               "--hide-scrollbars"
               (~ "--window-size=~a,~a" demo-frame-width demo-frame-height)
               (~ "--virtual-time-budget=~a" demo-budget)
               (~ "--screenshot=~a" frame)
               (~ "file://~a~a" (getcwd) (string-append "/" page)))
         #:dev-null? #t)
    frame))

(define (demo-frames!)
  "Photograph every state, and return (FRAME . DELAY) in the order shown.

Each frame is scaled once, here, rather than by the encoder: ImageMagick
resamples with a filter, and a GIF encoder that scaled would not."
  (let ((scaled (in-vicinity demo-dist "scaled")))
    (run (list "mkdir" "-p" scaled) #:verbose? #t)
    (map (lambda (state)
           (let* ((frame (demo-frame! (car state) (demo-state-script (cadr state))))
                  (small (in-vicinity scaled
                                      (~ "~a.gif"
                                         (string-drop-right (demo-basename frame) 4)))))
             (run (list "magick" frame
                        "-resize" (~ "~ax" demo-gif-width)
                        "-strip" "-depth" "8" small)
                  #:verbose? #t)
             (cons small (caddr state))))
         demo-states)))

(define (demo-gif! frames)
  "Stitch FRAMES into website/img/demo.gif, each shown for its own delay."
  (let ((target "website/img/demo.gif"))
    (run (append (list "gifsicle" "-O3" "--lossy=80" "--colors" "200")
                 (append-map (lambda (frame)
                               (list "-d" (number->string (cdr frame)) (car frame)))
                             frames)
                 (list "-o" target))
         #:verbose? #t)
    (log-info "Recorded ~a frames into ~a." (length frames) target)))

(define (demo-map!)
  "Crop the recording's own map into website/img/library-map.png.

The map sits below the fold of the recording's page, so it is not a frame:
the page is photographed once more, taller, and the card is cut out of it
where the chapter puts it."
  (let ((shot (in-vicinity demo-dist "map.png"))
        (target "website/img/library-map.png")
        (page (in-vicinity demo-dist (~ "html/~a" demo-page))))
    (run (list "chromium" "--headless" "--disable-gpu" "--no-sandbox"
               "--hide-scrollbars"
               (~ "--window-size=~a,~a" demo-frame-width 1720)
               (~ "--virtual-time-budget=~a" demo-budget)
               (~ "--screenshot=~a" shot)
               (~ "file://~a~a" (getcwd) (string-append "/" page)))
         #:dev-null? #t)
    (run (list "magick" shot "-crop" demo-map-crop "+repage" "-strip" target)
         #:verbose? #t)
    (log-info "Cropped the map into ~a." target)))

(define (demo)
  "Record website/img/demo.gif and website/img/library-map.png from the sources.

The recording is the page this program writes, photographed as it is used:
the index filtering a word a letter at a time, then the sheet of keys.  The
second picture is the map of a library, cut from a taller photograph of the
same page.

Run it after a change to the page, and commit both pictures with it.  It
needs a browser, ImageMagick and gifsicle on the PATH and nothing else --
not even a diagram renderer, because the page draws its own.  The states,
the window and the delays are fixed here, so the recording is the same
sequence on every machine; the pixels are the fonts and the browser that
drew them."
  (demo-tools!)
  (delete-file-recursively demo-dist)
  (demo-chapter!)
  (demo-html!)
  (demo-gif! (demo-frames!))
  (demo-map!))

(define (stats)
  "Regenerate manual/api/stats.texi, the measured statistics of this tree.

It is generated apart from `maak docs', and checked apart too: the chapter
names the commit it describes, so it is stale by one commit whenever
anything is committed after it, and a check that failed for that would
teach a reader to ignore the check.  `maak release' regenerates it, so the
tree a tag names carries numbers taken from that tree."
  (time-machine-manifest-shell
   (list "sh" "bin/dokgen" "stats"
         "--destination" "manual/api"
         "./src/dokgen")
   #:verbose? #t))

(define (docs-check)
  "Fail when manual/api/index.texi is not what the sources generate.

The reference is generated, so a committed copy that differs from a fresh one
is a procedure that was changed without the documentation following.  So is
the stylesheet and the script the chapter is read with.  The statistics
chapter is regenerated but not compared: it describes a commit, and any
commit after it makes it different by design.

Every name is documented, and every reference a docstring makes points at a
node the manual or the chapter documents: a promise the manual cannot keep is
the one disagreement a build can catch before a reader does."
  (assets-check)
  (docs)
  ;; The manual the chapter is included in is what answers a reference to one
  ;; of its nodes, so it is what `check' is given.
  (time-machine-manifest-shell
   (list "sh" "bin/dokgen" "check"
         "--manual" "manual/main.texi" "./src/dokgen")
   #:verbose? #t)
  ;; The stylesheet and the script are constants of the program, so a copy
  ;; that differs from them is a file that was edited by hand.
  (git:git (list "diff" "--exit-code" "--"
                 "manual/api/index.texi"
                 "manual/api/dokgen-index.json"
                 "manual/api/dokgen.css"
                 "manual/api/dokgen.js"
                 "manual/api/dokgen-mermaid.js")))

(define (manual)
  "Build the HTML manual into reports/manual.

Texinfo looks for an image where it is told to, not where the text that
names it lives, so the directory the generated chapter sits in goes on the
include path.  Nothing copies an image or a stylesheet into the output
either, so the diagrams, the stylesheet and the script are put beside the
pages that point at them."
  (run (list "mkdir" "-p" manual-dist))
  (time-machine-manifest-shell
   (list "makeinfo" "--html" (~ "--css-ref=~a" manual-css-url)
         "-c" "SHOW_TITLE=true" "-I" "manual/api"
         ;; The stylesheet and the script dokgen writes beside the chapter
         ;; are what make the pages read the way the manual shows; the site
         ;; stylesheet is already in the head, so these come after it.
         "-c" (shell-quote
               (string-append
                "EXTRA_HEAD="
                "<link rel=\"stylesheet\" href=\"dokgen.css\">"
                "<script src=\"dokgen.js\" defer></script>"))
         "-o" manual-dist "manual/main.texi")
   #:verbose? #t)
  (for-each (lambda (asset)
              (when (file-exists? (in-vicinity "manual/api" asset))
                (run (list "cp" (in-vicinity "manual/api" asset) manual-dist)
                     #:verbose? #t)))
            '("dokgen.css" "dokgen.js" "dokgen-index.json"
              "dokgen-mermaid.js"))
  (when (file-exists? (in-vicinity "manual/api" "diagrams"))
    (run (list "cp" "-r" "manual/api/diagrams" manual-dist) #:verbose? #t))
  (log-info "open file://~a/~a/index.html" (getcwd) manual-dist))

(define (deploy)
  "Build the manual and publish it, with the project page, to the web directory.

Deployment is a copy, the way the rest of jointhefreeworld.org is deployed: the
directory is emptied and the fresh build is put in its place, so a file this
build does not have does not linger beside the one that replaced it.  The build
is removed afterwards; what the tree keeps is the source."
  (manual)
  (log-info "publishing the page and the manual to ~a" deploy-directory)
  (delete-file-recursively deploy-directory)
  (cp "website" deploy-directory)
  (cp manual-dist (~ "~a/manual" deploy-directory))
  (delete-file-recursively manual-dist))

(define (repl)
  "A REPL with the library and the tests on the load path."
  (time-machine-manifest-shell (list "guile" "-L" "./src" "-L" ".")
                               #:verbose? #t))

;;; --- installing ---
;;;
;;; The launcher finds its modules relative to itself, so the tree is installed
;;; rather than only copied: bin/dokgen lands in $(prefix)/bin and the
;;; library in $(prefix)/share/guile/site/3.0.  A prefix the user owns needs no
;;; escalation.

(define (needs-sudo? prefix)
  "Return @code{#t} when @var{prefix} is not one this user can write."
  (not (or (string-prefix? (home-dir) prefix)
           (string-prefix? "/tmp" prefix))))

(define (install)
  "Install the library and the launcher under $(prefix)."
  (let* ((prefix (or (getenv "PREFIX") "/usr/local"))
         (site (~ "~a/share/guile/site/3.0" prefix))
         (bin (~ "~a/bin" prefix))
         (sudo? (needs-sudo? prefix)))
    (run (list "install" "-d" site bin) #:sudo? sudo? #:verbose? #t)
    (run (list "cp" "-r" "src/dokgen" site) #:sudo? sudo? #:verbose? #t)
    (run (list "install" "-m" "755" "bin/dokgen" bin)
         #:sudo? sudo? #:verbose? #t)))

(define (uninstall)
  "Remove what `install' put under $(prefix)."
  (let* ((prefix (or (getenv "PREFIX") "/usr/local"))
         (site (~ "~a/share/guile/site/3.0/dokgen" prefix))
         (bin (~ "~a/bin/dokgen" prefix)))
    (run (list "rm" "-rf" site bin)
         #:sudo? (needs-sudo? prefix) #:verbose? #t)))

(define (clean)
  "Remove build artefacts."
  (delete-file-recursively "reports"))

;; ====== Agent skills ======

;; AGENTS.md is generated, never edited by hand.  The section has two halves:
;; the data below, which is this project's, and the task itself, which is not.
;; Another repository copies the whole section and replaces the data - the
;; header, the pinned skills (repository, commit, path, licence) and the
;; practices - and `maak agents' writes its own AGENTS.md.  Regeneration is
;; deterministic: the same pins and the same text produce the same file, byte
;; for byte, and it needs nothing but curl.  The skill URLs assume GitHub, so a
;; skill hosted elsewhere needs a URL of its own.

(define ponytail-commit
  "96608e078b2d5ea607c5c3b8b5a54d1c1fba6846")

(define tdd-commit
  "22f0b463e7a5e579904dd6211a520321035526f7")

;; Name, repository, commit, the path the repository keeps the skill at and the
;; licence.  A skill arrives whole: trimming it means scanning for headings, and
;; such a scan cannot tell a heading from a `##' line inside a code fence.
(define agent-skills
  (list (list "ponytail"
              "DietrichGebert/ponytail"
              ponytail-commit
              "skills/ponytail/SKILL.md"
              "MIT")
        (list "test-driven-development"
              "obra/superpowers"
              tdd-commit
              "skills/test-driven-development/SKILL.md"
              "MIT")))

(define agent-skills-dir
  "reports/agent-skills")

(define agents-header
  "# AGENTS.md

Generated by `maak agents` from the pinned skills and the practices in
`maak.scm`; edit that task, never this file.  The pins and the text are the whole
input, so regenerating gives the same document.  The repository's own rules win
over general advice, and the narrowest rule here wins over the broadest.
")

;; Practices this project keeps.  They are short on purpose: a rule a reader
;; checks in a second is a rule that gets followed.  The pinned skills are the
;; long form of the same habits.
(define agent-practices
  (list
   "## Documentation

- Every user-visible change reaches the documentation: the chapter of the
  manual that owns the feature, the CLI reference for a flag, and the version
  history in `manual/main.texi` and `CHANGELOG.org` under the unreleased
  heading.
- The manual is Texinfo: `manual/main.texi` is written by hand, and
  `manual/api/index.texi` is generated by `maak docs` and never edited.
- Keep the menu in step with the nodes.  A node with no menu entry is a node
  nobody finds.
- Explain why and when, never what: the code already says what.  A docstring's
  first line works as a summary on its own.
- Spell an identifier the way the code spells it - the exact name, not a
  description of it.
- An example must run as written, copied from a real invocation.
- No promises about the future and no changelog in the manual's chapters;
  history lives in the version history and the changelog.
"
   "## Security

- No secrets in the tree.  Tokens, keys and passwords arrive through the
  environment, and no recipe, workflow or example embeds one.
- Validate at the edge: anything from a file, a report, a path or a subprocess
  is untrusted until it has been checked.
- Never build a shell string out of data.  Tasks pass argument lists, and Guile
  calls `(system \"program\" \"arg\")` or `open-pipe*`, never a command
  assembled with `string-append`.
- Do not `eval` or `read` input you did not write; parse with `(json)` or a
  reader built for the format.
- Escape what leaves the process: a name that came from input is escaped when
  it is written to XML, HTML or a data file.
- Fail closed.  A file that cannot be read is an error, not an empty result.
- Input never chooses the path of a written file; writes stay inside the
  directory reserved for them.
- A dependency is a security decision: it must be needed, MIT compatible and
  pinned.
- Report a vulnerability privately, not in a public issue.
"
   "## Performance

- Measure first.  A before and after belongs in the benchmark, and a speedup
  claimed without a number is not a speedup.
- Prefer not doing the work: cache it, skip it, batch it, or delete the call,
  before making the call faster.
- Then the algorithm, then the data structure (hash table, vector), then the
  micro-optimisation.  In that order, for that reason.
- Guile specifics: keep module resolution and long `assoc` chains out of loops,
  use `#:declarative?` modules and compiled `.go` files at startup, and reach
  for `statprof` instead of guessing where the time goes.
- A shortcut that buys speed costs clarity; it gets a measurement and a
  `shortcut:` comment saying what it costs and when to revisit it.
- Coverage instrumentation is slow by design: iterate without it, and measure
  before finishing.
"
   "## Architecture decisions

- A decision that is expensive to reverse gets a short record: the context, the
  decision, the consequences, and the alternatives that lost.  A small decision
  belongs in the commit body instead.
- Two paragraphs beat a design document; record the choice while it is still a
  choice, not after it has become a fact.
- An accepted record is not rewritten.  Supersede it with a new one and link the
  two directions.
- The record lives next to its subject: the documentation for anything a user
  would notice, the release notes for the release-level result.
- Changes to the public API, a file format, the pipeline or the licence get this
  treatment at a minimum in the commit body.
"
   "## Semantic versioning

- The project follows SemVer 2.0.0 for its public API: the exported functions,
  the CLI flags and environment variables, and the shape of its file formats.
- A breaking change bumps MAJOR, a new feature MINOR, a fix PATCH.  A new export
  is MINOR; removing or changing one is MAJOR.
- One version string, named everywhere it appears: the source, the build
  recipes, the manual page and the packaging.
- A release is a dated release-notes section, an annotated `vX.Y.Z` tag on the
  release commit, and a packaging checksum updated afterwards from the published
  archive.
"
   "## Conventional commits

- `type(scope): summary`, imperative, lower case, no full stop, about seventy
  characters.
- Types in use: `feat`, `fix`, `perf`, `refactor`, `test`, `docs`, `build`, `ci`,
  `chore`.  A `!` after the type or a `BREAKING CHANGE:` footer marks a MAJOR
  change, and says what breaks.
- The subject says what changed.  The body says why, and what was rejected.
- One logical change per commit: a refactor and a fix travel apart, so either
  can be reverted alone.
- Run the full validation task before committing, and never commit a red suite
  without saying so in the message.
- Reference the issue in the footer - `Closes #12` - not in the subject.
"
   "## Functional programming and immutability

- Pure functions in the core, effects at the edges.  Whatever touches the file
  system or the clock sits at the edge; the core does not.
- Prefer `let` and new values to `set!`.  Build results with `map`, `filter`,
  `fold` and named `let`, not with index loops that push into a list.
- A record is a value: construct a new one instead of mutating a shared one, and
  pass configuration as arguments or parameters rather than as globals.
- Handle an exception at the boundary: catch it there, turn it into a result
  record, and let the caller decide what it means.
- A function that both computes and prints is two functions.
- Temporary effects - a changed directory, a bound environment variable - go
  through `dynamic-wind`.
- Prefer the expression style: `if` and `cond` that return a value, not a branch
  that assigns one.
"
   "## Do not reinvent the wheel

- Guile's standard library first: `(ice-9 ...)` for the runtime, `(srfi srfi-1)`
  for lists, `(srfi srfi-9)` for records, `(srfi srfi-13)` for strings, `(json)`
  for JSON.  The project already depends on all of them.
- Then this codebase: read the existing modules before writing a helper, and use
  the one that is nearly right instead of adding a second one.
- A new dependency needs a reason the standard library cannot meet, a licence
  the project can carry, and a paragraph in the commit body.
- Prefer deleting a special case to writing code that handles it.
- The best diff removes lines and keeps the behaviour; the second best is a
  small diff that is obvious a year later.
"))

(define (slurp path)
  "Return the whole of @var{path} as a string."
  (call-with-input-file path
    (lambda (port)
      (let loop ((lines '())
                 (line (read-line port)))
        (if (eof-object? line)
            (string-concatenate-reverse lines)
            (loop (cons (string-append line "\n") lines)
                  (read-line port)))))))

(define (fetch-skill name repository commit path)
  "Download one skill pinned at @var{commit}, into the reports tree.

  Returns the skill's text."
  (let ((target (~ "~a/~a.md" agent-skills-dir name))
        (url (~ "https://raw.githubusercontent.com/~a/~a/~a"
                repository commit path)))
    (run (list "curl" "--fail" "--silent" "--show-error" "--location"
               "--output" target url)
         #:verbose? #t)
    (slurp target)))

(define (agents)
  "Regenerate AGENTS.md from the pinned skills and the practices."
  (run (list "mkdir" "-p" agent-skills-dir))
  ;; Every download happens before the file is opened, so a fetch that fails
  ;; leaves the previous AGENTS.md in place rather than a half-written one.
  (let ((skills (map (lambda (skill)
                       (append skill
                               (list (fetch-skill (list-ref skill 0)
                                                  (list-ref skill 1)
                                                  (list-ref skill 2)
                                                  (list-ref skill 3)))))
                     agent-skills)))
    (call-with-output-file "AGENTS.md"
      (lambda (port)
        (display agents-header port)
        (for-each (lambda (skill)
                    (format port
                            "~%## ~a~%~%`~a` at `~a`, `~a`, ~a licensed.~%~%"
                            (list-ref skill 0)
                            (list-ref skill 1)
                            (list-ref skill 2)
                            (list-ref skill 3)
                            (list-ref skill 4))
                    (display (list-ref skill 5) port))
                  skills)
        (for-each (lambda (practice)
                    (newline port)
                    (display practice port))
                  agent-practices)))))

;; ====== Releases ======
;;
;; One ritual, the same in every repository that keeps this block:
;;
;;   maak version        the version this checkout would be released as
;;   maak version-check  do the files that name the version name the same one?
;;   maak sync-version   write the version source's version into its copies
;;   maak release [X.Y.Z] [NOTES]
;;                       the whole ritual: the copies, the notes, the gate, the
;;                       commit, the tag, the push, and the release on the forge
;;
;; The version is written by hand once, in the version source.  Every other
;; place that cannot read it carries a copy, found by a regular expression
;; rather than by a line number, and only the captured span is ever rewritten,
;; so each file keeps its own wording, quoting and alignment.  A pattern that
;; stops matching is reported instead of silently checking nothing.
;;
;; The tasks are `version', `version-check', `sync-version' and `release'; the
;; procedures they are made of are hidden from the listings.

;; ---- What this repository calls things ------------------------------------

(define package-name "guile-dokgen")

;; The file the version is written by hand in, and the pattern that finds it
;; there -- the first group is the version.  #f when the repository keeps no
;; version of its own; then the newest tag is the version and `maak release
;; X.Y.Z' is how it moves.
(define version-source "src/dokgen/cli.scm")
(define version-source-pattern
  "\\(version \"([0-9]+\\.[0-9]+\\.[0-9]+)\"")

;; Every other file that carries the version, and the pattern that finds it
;; there.  The first group of each pattern is the version.
(define version-copies
  '(("manual/main.texi" . "@set VERSION ([0-9]+\\.[0-9]+\\.[0-9]+)")
    ("website/index.html" . "v([0-9]+\\.[0-9]+\\.[0-9]+)")
    ;; The badge keeps one name whatever it shows, so that a release rewrites
    ;; the number instead of renaming a file readers link to.
    ("badges/release.svg" . ">([0-9]+\\.[0-9]+\\.[0-9]+)<")))

;; The file the release notes are kept in, the level its release headings are
;; written at, and the heading its notes sit under.  #f when the repository
;; keeps no notes of its own.
(define changelog-file "CHANGELOG.org")
(define changelog-level "*")

;; The Debian changelog and the distribution recipe whose %changelog is a list
;; of releases.  #f where the repository has neither.
(define debian-changelog-file #f)
(define spec-file #f)

;; What has to pass before the release commit is made, as tasks of this file.
(define release-gate '("test"))

;; #t when the tag workflow publishes the release itself, with the artefacts
;; that repository ships; #f when `maak release' opens it on the forge.
(define release-by-workflow? #t)

;; Files whose *name* carries the version -- a badge that shows it, a formula
;; that is matched by it -- are listed here as the directory they live in and
;; the prefix their name carries, and `sync-version' renames them: rewriting the
;; references without renaming the file would leave a link to nothing.
(define version-paths '())

;; A file that records the version and has to be regenerated rather than
;; written -- a lock file naming the package's own version, or the API
;; reference this program generates -- is refreshed by this command once the
;; copies are written.  `()' where there is none.
(define version-refresh '("maak" "docs"))

;; The library's own helpers, bound under names of this block's making: a
;; repository is free to name a task `run' or `git', and such a task would
;; otherwise be what this ritual called.
(define release-run (@ (maak maak) run))
(define release-capture (@ (maak maak) capture))
(define release-read (@ (maak maak) read-file))
(define release-write (@ (maak maak) write-file))
(define release-move (@ (maak maak) mv))
(define release-git (@ (maak maak) git))
(define release-git-output (@ (maak maak) git-output))
(define release-git-tags (@ (maak maak) git-tags))
(define release-git-tag (@ (maak maak) git-tag))
(define release-git-describe-tag (@ (maak maak) git-describe-tag))
(define release-git-dirty? (@ (maak maak) git-dirty?))

;; ---- Reading and writing the version --------------------------------------

(define (release-text file)
  "Return the whole of FILE, or #f when the checkout does not keep it."
  (and file (file-exists? file) (release-read file)))

(define (release-match pattern text)
  "Return the version PATTERN finds in TEXT, or #f."
  (let ((found (and text (string-match pattern text))))
    (and found (match:substring found 1))))

(define (release-rewrite pattern text version)
  "Return TEXT with the span PATTERN captures replaced by VERSION."
  (regexp-substitute/global
   #f pattern text 'pre
   (lambda (match)
     (regexp-substitute/global #f "[0-9]+\\.[0-9]+\\.[0-9]+"
                               (match:substring match 0)
                               'pre version 'post))
   'post))

(define (release-version)
  "Return the version this checkout would be released as.

The version source answers, and a repository that keeps none is released as
the newest tag says."
  (or (release-match version-source-pattern (release-text version-source))
      (let ((tag (release-git-describe-tag)))
        (if (and tag (not (string=? tag "")))
            (let ((bare (if (string-prefix? "v" tag)
                            (substring tag 1)
                            tag)))
              (if (release-match "([0-9]+\\.[0-9]+\\.[0-9]+)" bare)
                  (release-match "([0-9]+\\.[0-9]+\\.[0-9]+)" bare)
                  (task-error "release: the newest tag (~a) names no version"
                              #:args (list tag)
                              #:hint "Name the version source, or tag a version.")))
            (task-error "release: this checkout names no version"
                        #:hint "Write one in the version source, or tag one.")))))

(define (release-disagreements version)
  "Return the copies that do not say VERSION, as (FILE . WHAT IT SAYS)."
  (let loop ((sites version-copies) (found '()))
    (if (null? sites)
        (reverse found)
        (let* ((site (car sites))
               (file (car site))
               (text (release-text file))
               (said (release-match (cdr site) text)))
          (cond ((not text)
                 (loop (cdr sites)
                       (cons (cons file "is not in the working tree") found)))
                ((not said)
                 (loop (cdr sites)
                       (cons (cons file "has no version this task can find")
                             found)))
                ((string=? said version) (loop (cdr sites) found))
                (else (loop (cdr sites) (cons (cons file said) found))))))))

(define (release-rename-in dir prefix names version)
  "Rename the NAMES under DIR that carry PREFIX and another version."
  (let loop ((names names) (renamed '()))
    (if (null? names)
        renamed
        (let* ((name (car names))
               (wanted (~ "^~a([0-9]+\\.[0-9]+\\.[0-9]+)" (regexp-quote prefix)))
               (found (string-match wanted name)))
          (if (and found (not (string=? (match:substring found 1) version)))
              (let* ((start (match:start found 1))
                     (end (match:end found 1))
                     (target (~ "~a~a~a"
                                (substring name 0 start)
                                version
                                (substring name end))))
                (release-move (~ "~a/~a" dir name) (~ "~a/~a" dir target))
                (loop (cdr names)
                      (cons (cons (~ "~a/~a" dir name) (~ "~a/~a" dir target))
                            renamed)))
              (loop (cdr names) renamed))))))

(define (release-rename! version)
  "Rename every file whose name carries another version, and return the pairs.

A missing directory is not an error: a project that keeps no badge keeps no
directory either, and a checkout is allowed to be a source tarball."
  (let loop ((places version-paths) (renamed '()))
    (if (null? places)
        (reverse renamed)
        (let* ((place (car places))
               (dir (car place))
               (prefix (cdr place))
               (names (if (file-exists? dir)
                          (string-split
                           (string-trim-both (release-capture (~ "ls -1 ~a" dir)))
                           #\newline)
                          '())))
          (loop (cdr places)
                (append (reverse (release-rename-in dir prefix names version))
                        renamed))))))

(define (release-stale-names version)
  "Return the files whose name carries a version other than VERSION."
  (let loop ((places version-paths) (stale '()))
    (if (null? places)
        (reverse stale)
        (let* ((place (car places))
               (dir (car place))
               (prefix (cdr place))
               (names (if (file-exists? dir)
                          (string-split
                           (string-trim-both (release-capture (~ "ls -1 ~a" dir)))
                           #\newline)
                          '())))
          (loop (cdr places)
                (append (reverse
                         (release-stale-in dir prefix names version))
                        stale))))))

(define (release-stale-in dir prefix names version)
  "Return the NAMES under DIR whose PREFIX is followed by another version."
  (let loop ((names names) (stale '()))
    (if (null? names)
        stale
        (let* ((name (car names))
               (wanted (~ "^~a([0-9]+\\.[0-9]+\\.[0-9]+)" (regexp-quote prefix)))
               (found (string-match wanted name)))
          (if (and found
                   (not (string=? (match:substring found 1) version)))
              (loop (cdr names) (cons (~ "~a/~a" dir name) stale))
              (loop (cdr names) stale))))))

(define (release-sync! version)
  "Write VERSION into every copy, and return the files that changed."
  (let loop ((sites version-copies) (changed '()))
    (if (null? sites)
        (reverse changed)
        (let* ((site (car sites))
               (file (car site))
               (text (release-text file)))
          (if (not text)
              (loop (cdr sites) changed)
              (let ((rewritten (release-rewrite (cdr site) text version)))
                (if (string=? text rewritten)
                    (loop (cdr sites) changed)
                    (begin
                      (release-write file rewritten)
                      (loop (cdr sites) (cons file changed))))))))))

;; ---- The words a release carries ------------------------------------------

(define (release-refresh!)
  "Regenerate the files that record the version rather than carry a copy."
  (unless (null? version-refresh)
    (release-run version-refresh #:verbose? #t)))

(define (release-indent text)
  "Return TEXT as the body of an Org bullet, its later lines indented."
  (let ((lines (string-split (string-trim-both text) #\newline)))
    (string-join
     (cons (car lines) (map (lambda (line) (~ "  ~a" line)) (cdr lines)))
     "\n")))

(define (release-day) (string-trim-both (release-capture "date +%Y-%m-%d")))

(define (release-stamp) (string-trim-both (release-capture "date -R")))

(define (release-maintainer)
  "Return the name and address a changelog entry is signed with."
  (~ "~a <~a>"
     (string-trim-both (release-git-output (list "config" "user.name")))
     (string-trim-both (release-git-output (list "config" "user.email")))))

(define (release-changelog-heading text)
  "Return the match of the first release heading in TEXT, or #f.

A release heading is `** v1.2.3' -- the level this file says its releases are
written at, and a version that may carry the `v' the file gives it.  It is
found by walking the matches rather than by anchoring with `^', which this
regexp engine reads as the start of the whole string rather than of a line."
  (let ((pattern (~ "~a(v?)([0-9]+\\.[0-9]+\\.[0-9]+)"
                    (regexp-quote (string-append changelog-level " ")))))
    (let loop ((offset 0))
      (let ((found (string-match pattern text offset)))
        (cond ((not found) #f)
              ((or (= (match:start found) 0)
                   (char=? (string-ref text (1- (match:start found))) #\newline))
               found)
              (else (loop (+ 1 (match:start found)))))))))

(define (release-changelog! version notes)
  "Write the entry for VERSION into the changelog, where the releases begin.

Returns the file when it changed, and #f when the repository keeps no notes or
the entry was already there."
  (let ((text (release-text changelog-file)))
    (if (not text)
        #f
        (let* ((heading (release-changelog-heading text))
               (prefix (if heading (match:substring heading 1) ""))
               (wanted (~ "~a ~a~a" changelog-level prefix version))
               (entry (~ "~a ~a~a (~a)\n\n~a* Changed\n\n- ~a\n\n"
                         changelog-level prefix version (release-day)
                         changelog-level (release-indent notes))))
          (if (string-contains text wanted)
              #f
              (if heading
                  (begin
                    (release-write changelog-file
                                   (~ "~a~a~a"
                                      (substring text 0 (match:start heading))
                                      entry
                                      (substring text (match:start heading))))
                    changelog-file)
                  (task-error "release: ~a has no release heading this task can find"
                              #:args (list changelog-file)
                              #:hint "Write one as (** v0.0.1 (2026-01-01)).")))))))

(define (release-debian! version notes)
  "Write the Debian changelog entry for VERSION, signed and dated today."
  (let ((text (release-text debian-changelog-file)))
    (and text
         (let* ((package (or (release-match "^(\\S+) \\(" text) package-name))
                (entry (~ "~a (~a-1) unstable; urgency=medium\n\n  * ~a\n\n -- ~a  ~a\n\n"
                          package version (release-indent notes)
                          (release-maintainer) (release-stamp))))
           (release-write debian-changelog-file (~ "~a~a" entry text))
           debian-changelog-file))))

(define (release-spec! version notes)
  "Write the %changelog entry for VERSION into the distribution recipe."
  (let ((text (release-text spec-file))
        ;; The recipe's dates are read in the C locale whatever the machine
        ;; says, so `rpm -q --changelog' reads the same everywhere.
        (stamp (string-trim-both (release-capture "LC_ALL=C date +'%a %b %d %Y'"))))
    (and text (string-contains text "%changelog")
         (let* ((at (+ (string-contains text "%changelog")
                       (string-length "%changelog")))
                (entry (~ "\n* ~a ~a - ~a\n- ~a"
                          stamp (release-maintainer) version
                          (release-indent notes))))
           (release-write spec-file (~ "~a~a~a"
                                    (substring text 0 at)
                                    entry
                                    (substring text at)))
           spec-file))))

(define (release-notes-text version notes)
  "Return the release notes for VERSION, read from a file when NOTES names one."
  (let ((notes (and notes (string-trim-both notes))))
    (cond ((not notes) "A version bump; nothing else changed.")
          ((file-exists? notes) (string-trim-both (read-file notes)))
          (else notes))))

(define (release-body version notes)
  "Return the body the release is published with.

A repository that keeps no notes file has none to point at, so the sentence
says what that checkout does instead of describing one it does not have."
  (~ "## Changed\n\n- ~a\n\n## Notes\n\n~a ~a: ~a\n"
     (release-indent notes) package-name version
     (if changelog-file
         "the notes are the changelog's, and the tag is on the commit that wrote them."
         "no tracked file carries the version, so the tag is the version and this release is its record.")))

;; ---- The gate, the commit, the tag, the push, the release -----------------

(define (release-gate!)
  "Run every task the release has to pass, in the order they are named."
  (for-each (lambda (task) (release-run (list "maak" task) #:verbose? #t))
            release-gate))

(define (release-commit! version notes)
  "Commit the release VERSION, and return what was committed.

A repository whose version lives in the tag has nothing to write into the tree,
and the release commit is still the record the tag points at, so it is allowed
to be empty."
  (let ((message (~ "chore: Release v~a\n\nWrite ~a into the files that carry the version, and the notes\nthat say what the release is.\n\n~a"
                    version version notes)))
    (release-git (list "commit" "--allow-empty" "--all" "-m" message) #:verbose? #t)
    message))

(define (release-tag! version)
  "Tag the release commit, and return the tag."
  (let ((tag (~ "v~a" version)))
    (if (member tag (release-git-tags))
        (task-error "release: ~a is already a tag; bump the version first"
                    #:args (list tag)
                    #:hint "Write the next version into the version source.")
        (begin
          (release-git-tag tag #:message (~ "~a ~a" package-name version))
          tag))))

(define (release-publish! version notes)
  "Push the release, and open it on the forge unless the tag workflow does."
  (let* ((tag (~ "v~a" version))
         (branch (string-trim-both
                  (release-git-output (list "rev-parse" "--abbrev-ref" "HEAD")))))
    (release-git (list "push" "origin" branch) #:verbose? #t)
    (release-git (list "push" "origin" tag) #:verbose? #t)
    (if release-by-workflow?
        (log-info "Tagged ~a; the tag workflow publishes the release." tag)
        (begin
          (release-run (list "gh" "release" "create" tag
                     "--title" (~ "~a ~a" package-name version)
                     "--notes" (release-body version notes))
               #:verbose? #t)
          (log-info "Released ~a ~a." package-name version)))))

;; ---- The tasks ------------------------------------------------------------

(define (version)
  "Print the version this checkout would be released as."
  (log-info "~a ~a" package-name (release-version)))

(define (version-check)
  "Check that every file that names the version names the same one.

This is the reading half of `sync-version', and what a pipeline runs: a copy
that drifted is a release that would ship two answers to what it is."
  (let* ((version (release-version))
         (wrong (append (release-disagreements version)
                        (map (lambda (file)
                               (cons file "is named for another version"))
                             (release-stale-names version)))))
    (if (null? wrong)
        (log-info "Every file that names the version says ~a~a."
                  version
                  (if (null? version-copies)
                      ""
                      (~ " (~a file~a)"
                         (length version-copies)
                         (if (= 1 (length version-copies)) "" "s"))))
        (begin
          (for-each (lambda (each)
                      (log-error "~a says ~a" (car each) (cdr each)))
                    wrong)
          (task-error "version-check: ~a file(s) disagree with ~a"
                      #:args (list (length wrong) version)
                      #:hint "Run `maak sync-version' to write the copies.")))))

(define (sync-version)
  "Write the version source's version into every file that carries a copy."
  (let* ((version (release-version))
         (changed (release-sync! version))
         (renamed (begin (release-refresh!) (release-rename! version))))
    (when (null? changed)
      (log-info "Every copy already says ~a." version))
    (for-each (lambda (file) (log-info "Wrote ~a into ~a." version file))
              changed)
    (for-each (lambda (pair)
                (log-info "Renamed ~a to ~a." (car pair) (cdr pair)))
              renamed)))

(define* (release #:optional version notes)
  "Cut a release: the copies, the notes, the gate, the commit, the tag, the push.

With VERSION, the version moves to it first -- written into the version source
-- and without one the version already written is released.  NOTES is what the
release says about itself: a sentence, or the name of a file that holds it.
They go into the changelog, the Debian changelog, the distribution recipe, and
the release on the forge.

The worktree has to be clean before this runs, so that the release commit is
the release and not everything a reader had in progress.  A version whose tag
already exists is refused rather than retagged, and a release whose gate fails
is not committed at all."
  (when (release-git-dirty?)
    (task-error "release: the worktree is not clean"
                #:hint "Commit or stash what is in progress, then run it again."))
  (let* ((version (if version
                      (begin
                        (unless (release-match "^([0-9]+\\.[0-9]+\\.[0-9]+)$" version)
                          (task-error "release: ~a does not look like a version"
                                      #:args (list version)
                                      #:hint "Name one as X.Y.Z."))
                        (when version-source
                          (let ((text (release-text version-source)))
                            (unless text
                              (task-error "release: no ~a in the working tree"
                                          #:args (list version-source)))
                            (release-write version-source
                                        (release-rewrite version-source-pattern
                                                         text version))))
                        version)
                      (release-version)))
         (tag (~ "v~a" version))
         (notes (release-notes-text version notes)))
    (when (member tag (release-git-tags))
      (task-error "release: ~a is already a tag; bump the version first"
                  #:args (list tag)
                  #:hint "Run `maak release X.Y.Z' with the next version."))
    (log-info "Releasing ~a ~a." package-name version)
    (release-sync! version)
    (release-refresh!)
    (release-rename! version)
    (release-changelog! version notes)
    (release-debian! version notes)
    (release-spec! version notes)
    (let ((wrong (release-disagreements version)))
      (unless (null? wrong)
        (for-each (lambda (each) (log-error "~a says ~a" (car each) (cdr each)))
                  wrong)
        (task-error "release: the copies do not agree on ~a" #:args (list version))))
    (release-gate!)
    (release-commit! version notes)
    (release-tag! version)
    (release-publish! version notes)))

;; The procedures above are what the tasks are made of, not tasks of their own:
;; the module's export list names the four tasks a project runs, and maak reads
;; the task list from it.
