;; guile-dokgen --- test: veritas/unit/commands-spec
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

#| What the four commands write: the API chapter, the pages rendered from it,
the report a `check' makes, and the statistics chapter.  Every case runs the
command it names into a destination of its own under /tmp, so a case that
fails leaves the others untouched and the tree never holds a build artefact.

A renderer is a command line, so a case that wants a diagram drawn passes a
shell script from test/ instead of installing mermaid-cli or gnuplot. |#

(define-module (veritas unit commands-spec)
  #:use-module (dokgen commands)
  #:use-module (ice-9 ftw)
  #:use-module (ice-9 format)
  #:use-module (ice-9 textual-ports)
  #:use-module (veritas all))

;; Two libraries: one with gaps in it, and one a check has nothing to say
;; about.  Each is a directory whose modules are named after it, which is how
;; a project lays its own tree out.
(define LIBRARY "test/examplelib")
(define CLEAN_LIBRARY "test/cleanlib")
(define PLOT_LIBRARY "test/plotlib")
(define PROSE_LIBRARY "test/proselib")
;; A library whose docstrings point at nodes, and the manual its chapter is
;; included in: what a reference check reads.
(define REFERENCE_LIBRARY "test/reflib")
(define REFERENCE_MANUAL "test/reflib/manual.texi")

(define FAKE_MERMAID "sh test/fake-mermaid %i %o")
(define FAKE_GNUPLOT "sh test/fake-gnuplot %i %o")

;; Every destination of this run, so one sweep removes all of them.
(define TEST_ROOT (format #f "/tmp/dokgen-commands-~a" (getpid)))

(define* (chapter-into name
                       #:key (library LIBRARY)
                       (mermaid FAKE_MERMAID)
                       (gnuplot ""))
  "Write the API chapter of LIBRARY into a destination of its own.

@var{name} tells this destination apart from the ones the other cases write,
so no case depends on the order the suite runs in.  The destination is
returned."
  (let ((where (format #f "~a/~a" TEST_ROOT name)))
    (api (list library) where mermaid gnuplot)
    where))

(define* (stats-into name #:key (library LIBRARY))
  "Write the statistics chapter of LIBRARY into a destination of its own."
  (let ((where (format #f "~a/~a" TEST_ROOT name)))
    (stats (list library) where)
    where))

(define (text-of file)
  "Return the whole of FILE, which a command just wrote."
  (call-with-input-file file get-string-all))

(define (chapter-of destination)
  "Return the API chapter written to DESTINATION."
  (text-of (format #f "~a/index.texi" destination)))

(define (stats-of destination)
  "Return the statistics chapter written to DESTINATION."
  (text-of (format #f "~a/stats.texi" destination)))

(define (holds-file-of-type? directory suffix)
  "Return @code{#t} when DIRECTORY holds a file whose name ends in SUFFIX."
  (pair? (scandir directory
                  (lambda (name) (string-suffix? suffix name)))))

(define* (site-into name
                    #:key (library LIBRARY) (title "") (css "")
                    (one-page #false))
  "Render LIBRARY's API chapter as a site, one page or many, into a
destination of its own, and return the destination.

@var{name} tells this site apart from the ones the other cases write, so no
case depends on the order the suite runs in.  Nothing draws a diagram here: a
renderer is a program the machine may not have, and what these cases are
about is the pages."
  (let ((where (format #f "~a/~a" TEST_ROOT name)))
    (html (list library)
          #:destination where
          #:title title
          #:css css
          #:one-page one-page
          #:mermaid-command ""
          #:gnuplot-command "")
    where))

(define (site-dir destination)
  "Return the directory DESTINATION's pages are written to."
  (format #f "~a/html" destination))

(define* (export-into name #:key (format-name "markdown") (library LIBRARY))
  "Export LIBRARY in FORMAT into a destination of its own, and return it.

@var{name} tells this destination apart from the ones the other cases write,
so no case depends on the order the suite runs in.  Nothing draws a diagram
here: what these cases are about is the document."
  (let ((where (format #f "~a/~a" TEST_ROOT name)))
    (export-documentation (list library)
                          #:format-name format-name
                          #:destination where
                          #:mermaid-command ""
                          #:gnuplot-command "")
    where))

(define (page-of destination name)
  "Return the page NAME of the site DESTINATION was rendered into."
  (text-of (format #f "~a/~a" (site-dir destination) name)))

(define check-suite
  (suite "The check command counts the gaps in a documented API"
         (test "a library with two undocumented procedures counts two"
               (assert-equal #:expect 2
                             #:got (check (list LIBRARY))))
         (test "a library with no gap counts none"
               (assert-equal #:expect 0
                             #:got (check (list CLEAN_LIBRARY))))
         (test "the report names the module and the name, so it can be fixed"
               (assert-contains #:expect
                                (with-output-to-string
                                  (lambda () (check (list LIBRARY))))
                                #:got
                                "undocumented: (examplelib mixed) blank-docstring"))))

(define reference-suite
  (suite "The check command reads the references a docstring makes"
         ;; A reference is a promise the manual makes to a reader, and one
         ;; that points at a node nobody writes is the promise the manual
         ;; cannot keep.  It is knowable at generation time, so it is what
         ;; `check' answers for.
         (test "a reference to a node nothing documents is reported"
               (assert-contains
                #:expect (with-output-to-string
                           (lambda ()
                             (check (list REFERENCE_LIBRARY)
                                    #:manual REFERENCE_MANUAL)))
                #:got "reference: (reflib references) No Where"
                #:name "the report names the module and the node"))
         (test "the manual the chapter is included in answers the nodes it documents"
               (assert-equal
                #:expect 1
                #:got (check (list REFERENCE_LIBRARY) #:manual REFERENCE_MANUAL)
                #:name "only the reference nothing documents is counted"))
         (test "a node this run generates answers a reference to it"
               (assert-not-contains
                #:name "the module's own node is not reported"
                #:expect (with-output-to-string
                           (lambda ()
                             (check (list REFERENCE_LIBRARY)
                                    #:manual REFERENCE_MANUAL)))
                #:got "reflib_references"))
         (test "without the manual, a reference to it is a question as well"
               (assert-equal #:expect 2
                             #:got (check (list REFERENCE_LIBRARY))
                             #:name "two references resolve to nothing it was given"))
         (test "a reference to a manual dokgen was not given is left alone"
               (assert-not-contains
                #:name "another manual's node is not a gap in this one"
                #:expect (with-output-to-string
                           (lambda ()
                             (check (list REFERENCE_LIBRARY)
                                    #:manual REFERENCE_MANUAL)))
                #:got "Top"))
         ;; A manual that cannot be read answers nothing, and a check that
         ;; answered half its question would be a check nobody could trust.
         (test "a manual that is not a file is refused, not ignored"
               (assert-equal
                #:expect 1
                #:got (check (list REFERENCE_LIBRARY)
                             #:manual "no/such/manual.texi")
                #:name "the run is not answered as if the manual were empty"))))

(define api-suite
  (suite "The api command writes the chapter a manual includes"
         (test "the chapter is written where the command was told"
               (let ((where (chapter-into "written")))
                 (assert-true (file-exists?
                               (format #f "~a/index.texi" where)))))
         (test "a docstring mention of a name the chapter documents is a reference"
               (assert-contains
                #:expect (chapter-of (chapter-into "prose-references"
                                                   #:library PROSE_LIBRARY))
                #:got "@ref{proselib_prose_helper,helper}"
                #:name "the mention points at the definition"))
         (test "a mention of a name the module keeps private is reported"
               (assert-contains
                #:expect (with-output-to-string
                           (lambda ()
                             (api (list PROSE_LIBRARY)
                                  (format #f "~a/prose-report" TEST_ROOT)
                                  "" "")))
                #:got (string-append
                       "mention: (proselib prose) private-helper is defined")
                #:name "the report says where the name is not"))
         (test "the module has a node of its own, so a reader can find it"
               (assert-contains #:expect (chapter-of (chapter-into "named"))
                                #:got "@node examplelib_diagrammed"))
         (test "a definition carries the source behind it, behind a marker"
               (let ((chapter (chapter-of (chapter-into "source"))))
                 (assert-contains
                  #:expect chapter
                  #:got
                  "@anchor{dk_source_examplelib_mixed_documented}"
                  #:name "the panel is marked with an anchor")
                 (assert-contains
                  #:expect chapter
                  #:got
                  "(define (documented)\n  \"This procedure says what it does.\""
                  #:name "the form the module writes is in it")))
         (test "a diagram is referenced as an image the build drew"
               (assert-contains
                #:expect (chapter-of (chapter-into "drawn"))
                #:got "@image{diagrams/examplelib_diagrammed-"))
         ;; The image is the fallback a reader without the script keeps; the
         ;; source is what the page draws, in the page's own palette.
         (test "the page is given the diagram's source, and the image as its fallback"
               (let ((chapter (chapter-of (chapter-into "drawn-source"))))
                 (assert-contains #:expect chapter #:got "@ifhtml"
                                  #:name "the source sits in a block only a page keeps")
                 (assert-contains #:expect chapter #:got "%% dokgen-mermaid"
                                  #:name "the script can tell the source from a sample")))
         (test "the image of a diagram is written beside the chapter"
               (assert-true (holds-file-of-type?
                             (format #f "~a/diagrams" (chapter-into "rendered"))
                             ".png")))
         (test "the stylesheet and the scripts go beside the chapter"
               (let ((where (chapter-into "assets")))
                 (assert-true (file-exists? (format #f "~a/dokgen.css" where))
                              #:name "the stylesheet")
                 (assert-true (file-exists? (format #f "~a/dokgen.js" where))
                              #:name "the script")
                 (assert-true
                  (file-exists? (format #f "~a/dokgen-mermaid.js" where))
                  #:name "the bundled renderer")))
         (test "an image already written is kept when nothing redraws it"
               (let ((where (chapter-into "kept")))
                 ;; The same destination twice: the second run is told to
                 ;; draw nothing, and the image the first one drew stays.
                 (api (list LIBRARY) where "" "")
                 (assert-contains #:expect (chapter-of where)
                                  #:got "@image{diagrams/examplelib_diagrammed-")))
         (test "a diagram with no image and no renderer is kept as source"
               (let ((chapter (chapter-of (chapter-into "bare" #:mermaid ""))))
                 (assert-contains #:expect chapter #:got "@example"
                                  #:name "the source is an example block")
                 (assert-contains #:expect chapter #:got "%% dokgen-mermaid"
                                  #:name "the page can tell it from a sample")))
         (test "a gnuplot diagram is drawn with the command it was given"
               (let ((where (chapter-into "plot"
                                          #:library PLOT_LIBRARY
                                          #:mermaid ""
                                          #:gnuplot FAKE_GNUPLOT)))
                 (assert-contains #:expect (chapter-of where)
                                  #:got "@image{diagrams/plotlib_plot-"
                                  #:name "the plot is an image")
                 (assert-true (holds-file-of-type?
                               (format #f "~a/diagrams" where) ".svg")
                              #:name "the plot is drawn as SVG")))
         (test "a plot with no renderer stays readable as source"
               (assert-contains
                #:expect (chapter-of (chapter-into "plot-bare"
                                                   #:library PLOT_LIBRARY
                                                   #:mermaid ""
                                                   #:gnuplot ""))
                #:got "Gnuplot diagram, as source:"))
         ;; A chapter of forty modules is one file, so a change to one
         ;; docstring is a change to a file nobody can read a diff of.  Split,
         ;; the index names the module and the module's file holds its own.
         (test "a split chapter writes one file per module, and an index that includes them"
               (let* ((where (format #f "~a/split" TEST_ROOT))
                      (index (begin (api (list LIBRARY) where "" "" #:split #true)
                                    (chapter-of where))))
                 (assert-contains #:expect index
                                  #:got "@include examplelib_diagrammed.texi"
                                  #:name "the index names the module's own file")
                 (assert-contains #:expect index
                                  #:got "@node API"
                                  #:name "the chapter's own node stays in the index")
                 (assert-true (file-exists?
                               (format #f "~a/examplelib_diagrammed.texi" where))
                              #:name "the module's file is written beside it")
                 (assert-contains
                  #:expect (text-of (format #f "~a/examplelib_mixed.texi" where))
                  #:got "@node examplelib_mixed"
                  #:name "and it holds the node a reference points at")
                 (assert-contains
                  #:expect (text-of (format #f "~a/examplelib_mixed.texi" where))
                  #:got "(examplelib mixed)"
                  #:name "with the heading a reader meets")))))

(define html-suite
  (suite "The html command renders the chapter as a site a reader can open"
         (test "the manual the pages are made from includes the chapter"
               (let* ((where (site-into "html-manual"))
                      (manual (text-of (format #f "~a/manual.texi" where))))
                 (assert-contains #:expect manual #:got "@include index.texi"
                                  #:name "the chapter is included by the manual")
                 (assert-contains #:expect manual #:got "@settitle Examplelib API"
                                  #:name "a library names its own manual")
                 (assert-contains #:expect manual
                                  #:got "@item @ref{examplelib_mixed,(examplelib mixed)}"
                                  #:name "the page a site opens on lists its modules")))
         (test "a title a reader typed is escaped, and stays one line"
               (let* ((where (site-into "html-title"
                                        #:title "A @code{x}\nsecond line"))
                      (manual (text-of (format #f "~a/manual.texi" where))))
                 (assert-contains #:expect manual #:got "@@code@{x@}"
                                  #:name "the markup in the title is text")
                 (assert-contains #:expect manual #:got "@settitle A @@code@{x@} second line"
                                  #:name "the title is one line, whatever was typed")))
         (test "a split build gives every node a page of its own"
               (let* ((where (site-into "html-split"))
                      (site (site-dir where)))
                 (assert-true (file-exists? (format #f "~a/index.html" site))
                              #:name "the manual has an entry page")
                 (assert-true (file-exists? (format #f "~a/API.html" site))
                              #:name "the chapter is a page, not a fragment")))
         (test "a one-page build puts the whole chapter in one page"
               (let* ((where (site-into "html-one-page" #:one-page #true))
                      (site (site-dir where)))
                 (assert-true (file-exists? (format #f "~a/index.html" site))
                              #:name "the page is the manual")
                 (assert-true (not (file-exists? (format #f "~a/API.html" site)))
                              #:name "no node has a page of its own")
                 (assert-contains #:expect (page-of where "index.html")
                                  #:got "(examplelib mixed)"
                                  #:name "the module is read in the one page")))
         (test "the stylesheet, the script and the diagrams are beside the pages"
               (let* ((where (site-into "html-assets"))
                      (site (site-dir where)))
                 (assert-true (file-exists? (format #f "~a/dokgen.css" site))
                              #:name "the stylesheet")
                 (assert-true (file-exists? (format #f "~a/dokgen.js" site))
                              #:name "the script")
                 (assert-true (file-exists?
                               (format #f "~a/dokgen-index.json" site))
                              #:name "the index of the whole manual")
                 (assert-true (file-exists? (format #f "~a/diagrams" site))
                              #:name "the directory a page's diagrams are in")))
         (test "a stylesheet the site already has is linked before the page's own"
               (let* ((where (site-into "html-css"
                                        #:css "https://example.org/site.css"))
                      (page (page-of where "index.html"))
                      (site (string-contains page "https://example.org/site.css"))
                      (own (string-contains page "href=\"dokgen.css\"")))
                 (assert-true (and site own (< site own))
                              #:name "the site names the colours, the chapter draws the page")
                 (assert-contains #:expect page #:got "src=\"dokgen.js\""
                                  #:name "with the script the page is read with")))))

(define export-suite
  (suite "The export command writes the reference in another format"
         (test "markdown is one file per module, and an index that links them"
               (let* ((where (export-into "export-markdown"))
                      (dir (format #f "~a/markdown" where)))
                 (assert-true (file-exists? (format #f "~a/index.md" dir))
                              #:name "the index")
                 (assert-true
                  (file-exists? (format #f "~a/examplelib_mixed.md" dir))
                  #:name "the module's own file")
                 (assert-contains
                  #:expect (text-of (format #f "~a/index.md" dir))
                  #:got "(examplelib_mixed.md)"
                  #:name "and the index links it")))
         (test "a module's Markdown holds the names it documents"
               (let ((where (export-into "export-markdown-names")))
                 (assert-contains
                  #:expect (text-of (format #f "~a/markdown/examplelib_mixed.md"
                                             where))
                  #:got "### documented"
                  #:name "every name reaches the file")))
         (test "org is the same document as Org"
               (let* ((where (export-into "export-org" #:format-name "org"))
                      (dir (format #f "~a/org" where)))
                 (assert-true (file-exists? (format #f "~a/index.org" dir))
                              #:name "the index")
                 (assert-contains
                  #:expect (text-of (format #f "~a/examplelib_mixed.org" dir))
                  #:got "** documented"
                  #:name "every name reaches the file")))
         (test "latex is the chapter rendered by Texinfo"
               (let* ((where (export-into "export-latex" #:format-name "latex"))
                      (file (format #f "~a/latex/index.tex" where)))
                 (assert-true (file-exists? file) #:name "the document")
                 (assert-contains #:expect (text-of file)
                                  #:got "Examplelib API"
                                  #:name "the library names it")))
         (test "a format nobody knows writes nothing and says so"
               (let ((where (format #f "~a/export-unknown" TEST_ROOT)))
                 (assert-true (not (export-documentation
                                    (list LIBRARY)
                                    #:format-name "rtf"
                                    #:destination where))
                              #:name "the caller is told")
                 (assert-true (not (file-exists? where))
                              #:name "and nothing is written")))
         (test "a PDF with no TeX on the PATH is refused, not half-built"
               (let ((where (format #f "~a/export-pdf" TEST_ROOT))
                     (path (getenv "PATH")))
                 (dynamic-wind
                  (lambda () (setenv "PATH" "/nonexistent"))
                  (lambda ()
                    (assert-true (not (export-documentation
                                       (list LIBRARY)
                                       #:format-name "pdf"
                                       #:destination where))
                                 #:name "the caller is told")
                    (assert-true (not (file-exists? where))
                                 #:name "and nothing is written"))
                  (lambda () (setenv "PATH" path)))))
         (test "a document Texinfo renders is refused without texi2any"
               (let ((where (format #f "~a/export-latex-no-renderer" TEST_ROOT))
                     (path (getenv "PATH")))
                 (dynamic-wind
                  (lambda () (setenv "PATH" "/nonexistent"))
                  (lambda ()
                    (assert-true (not (export-documentation
                                       (list LIBRARY)
                                       #:format-name "latex"
                                       #:destination where))
                                 #:name "the caller is told")
                    (assert-true (not (file-exists? where))
                                 #:name "and nothing is written"))
                  (lambda () (setenv "PATH" path)))))
         (test "a site is refused without texi2any"
               (let ((where (format #f "~a/html-no-renderer" TEST_ROOT))
                     (path (getenv "PATH")))
                 (dynamic-wind
                  (lambda () (setenv "PATH" "/nonexistent"))
                  (lambda ()
                    (assert-true (not (html (list LIBRARY)
                                            #:destination where
                                            #:mermaid-command ""
                                            #:gnuplot-command ""))
                                 #:name "the caller is told")
                    (assert-true (not (file-exists? where))
                                 #:name "and nothing is written"))
                  (lambda () (setenv "PATH" path)))))))

(define stats-suite
  (suite "The stats command measures the tree it was pointed at"
         (test "the chapter is written beside the API chapter"
               (assert-true
                (file-exists?
                 (format #f "~a/stats.texi" (stats-into "measured")))))
         (test "the chapter is titled the way a manual includes it"
               (assert-contains #:expect (stats-of (stats-into "titled"))
                                #:got "@chapter Statistics"))
         (test "the chapter is read with the same stylesheet and script"
               (let ((where (stats-into "readable")))
                 (assert-true (file-exists? (format #f "~a/dokgen.css" where))
                              #:name "the stylesheet")
                 (assert-true (file-exists? (format #f "~a/dokgen.js" where))
                              #:name "the script")))
         (test "the size of what was measured is reported"
               (assert-contains #:expect (stats-of (stats-into "sized"))
                                #:got "lines of code"))
         (test "how much of the API is documented is reported"
               (assert-contains #:expect (stats-of (stats-into "coverage"))
                                #:got "2 of the 4 exported"))
         (test "every module is a row of the coverage table"
               (let ((chapter (stats-of (stats-into "table"))))
                 (assert-contains #:expect chapter
                                 #:got "@section Which modules are documented"
                                 #:name "the table has a section")
                 (assert-contains #:expect chapter
                                 #:got "(examplelib mixed)"
                                 #:name "a module with gaps is a row")
                 (assert-contains #:expect chapter
                                 #:got "(examplelib diagrammed)"
                                 #:name "so is a module without them")))
         (test "the page counts the same gap the table does"
               (assert-contains #:expect (chapter-of (chapter-into "gaps"))
                                #:got "2 of 3 names have no docstring: "
                                #:name "the module section names the gap"))))

(define (forget-destinations . _context)
  "Remove every destination this run wrote.

The suite's after-all hook hands the run context over, which a sweep of a
directory has no use for."
  ;; `rm -rf' and not a recursive delete from a library: the suite takes no
  ;; dependency it does not test.
  (false-if-exception (system* "rm" "-rf" TEST_ROOT)))

(define (spec)
  (veritas-run
   (suite "The dokgen commands"
          ;; One sweep after the last case, however the cases were ordered.
          #:after-all forget-destinations
          check-suite
          reference-suite
          api-suite
          html-suite
          export-suite
          stats-suite)))
