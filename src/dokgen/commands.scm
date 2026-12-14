;; guile-dokgen --- the commands the program runs
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

#| This module defines procedures that are associated to every command
provided by the command-line interface of the @command{dokgen}
program. See the @ref{CLI} and @xref{dokgen_cli, (dokgen cli)}
sections for additional information.

The variable @code{DEFAULT_DOC_PATH} is the directory where the API
documentation is saved when the user does not choose one; its value is
@samp{doc/api}. The documentation is written to a file named
@file{index.texi} inside that directory, and the images of the mermaid
diagrams it holds go in a @file{diagrams} directory beside it.

The procedure @code{api} writes that documentation; @code{check} only
reads, and says which of the exported names are documented nowhere.

```mermaid
graph LR
  sources["Scheme files and directories"] --> modules["module names"]
  modules --> exports["exported objects"]
  exports --> stexi["stexi"]
  stexi --> chapter["index.texi"]
```
|#

;;; Code:

(define-module (dokgen commands)
  #:declarative? #false                 ; Because it loads modules.
  #:use-module ((dokgen assets) #:prefix assets:)
  #:use-module ((dokgen data) #:prefix data:)
  #:use-module ((dokgen diagrams) #:prefix diagrams:)
  #:use-module ((dokgen stats) #:prefix stats:)
  #:use-module ((dokgen templates prose) #:prefix prose:)
  #:use-module ((dokgen templates stexi) #:prefix stexi:)
  #:use-module (dokgen writer)
  #:use-module (ice-9 format)
  #:use-module (ice-9 ftw)
  #:use-module (ice-9 regex)
  #:use-module (ice-9 textual-ports)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-13)
  #:use-module (texinfo serialize)
  #:export (DEFAULT_DOC_PATH

             api
             check
             export-documentation
             html
             stats))


;;; CONSTANTS

;; Directory where the API documentation is saved by default.
(define DEFAULT_DOC_PATH "doc/api")
;; Name of the file, inside the destination, that holds the API chapter.
(define DEFAULT_API_FILE_INDEX "index.texi")
;; Name of the file, inside the destination, that holds the statistics.
(define DEFAULT_STATS_FILE_INDEX "stats.texi")
;; Name of the file, inside the destination, that holds the index of the
;; whole manual: every module, section and name, for the page to search.
(define DEFAULT_MANUAL_INDEX_FILE "dokgen-index.json")


;;; COMMANDS

(define (source-tree sources)
  "Return the directory the modules are named from and the files under SOURCES.

  @strong{sources} (list of strings):
    Absolute or relative paths to Scheme files and directories.

  @strong{Return value} (list):
    The parent directory of the first source, and every Scheme file under
    all of them, sorted, so that a run means the same thing twice."
  (let* [(paths
          ;; Cleaned, absolute paths to the code sources.
          (map (lambda (source)
                 (canonicalize-path
                  (if (absolute-file-name? source)
                      source
                      (string-append (getcwd)
                                     file-name-separator-string
                                     source))))
               sources))
         (files (sort (append-map (lambda (path)
                                    (if (eq? 'directory (stat:type (stat path)))
                                        (data:get-file-paths path)
                                        (list path)))
                                  paths)
                      string<?))]
    (list (dirname (first paths)) files)))

(define (module-names-of sources)
  "Return the names of the modules SOURCES hold, and make them loadable.

  @strong{sources} (list of strings):
    Absolute or relative paths to Scheme files and directories.

  @strong{Return value} (list of lists of symbols):
    The module name of every Scheme file under SOURCES, in the order a
    reader meets them, with the directory that holds them added to the
    load path so that they can be inspected."
  (let* [(tree (source-tree sources))
         (parent (first tree))]
    ;; The modules are inspected, so the directory holding them has to be
    ;; on the load path.
    (add-to-load-path parent)
    (map (lambda (file) (data:file-path->module-name file parent))
         (second tree))))

(define (chapter-names module-names)
  "Return the names the chapter documents, each with the modules that export it.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter has a section for.

  @strong{Return value} (list):
    An alist of the exported names, in the order the modules are read, so
    that a docstring's mention of one can become a reference to its
    definition.  A name two modules export is in the table with both."
  (fold (lambda (module-name table)
          (fold (lambda (symbol table)
                  (let [(entry (assq symbol table))]
                    (if entry
                        (begin (set-cdr! entry (append (cdr entry)
                                                       (list module-name)))
                               table)
                        (cons (list symbol module-name) table))))
                table
                (data:api-symbols (resolve-interface module-name))))
        '()
        module-names))

(define (module-file-name module-name)
  "Return the name of the file MODULE-NAME's section is written to.

  @strong{module-name} (list of symbols):
    For example: @code{'(dokgen cli)}.

  @strong{Return value} (string):
    The node the section is written at, and the extension Texinfo reads:
    @file{dokgen_cli.texi}, so that a diff names the module it changed."
  (string-append (stexi:module-id module-name) ".texi"))

(define (write-sections! module-names sections destination)
  "Write the section of every module to a file of its own, and return the
nodes that include them.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents.

  @strong{sections} (list of stexi):
    Their sections, in the same order.

  @strong{destination} (string):
    The directory the chapter is written to; a section is written beside
    it, where an @@code{@@include} from the chapter finds it.

  @strong{Return value} (list of stexi):
    One @code{@@include} per module, in the order the chapter documents
    them, for @code{api-chapter} to end with."
  (map (lambda (module-name section)
         (save (stexi->texi section)
               (string-append destination file-name-separator-string
                              (module-file-name module-name)))
         `(include ,(module-file-name module-name)))
       module-names
       sections))

(define (report-mentions report)
  "Print the mentions that could not become a reference.

  @strong{report} (list):
    The mentions a run of @code{api} gathered, each as the kind that
    stopped it, the module it is written in and the name it spells."
  (for-each
   (lambda (entry)
     (let [(kind (first entry))
           (module-name (second entry))
           (symbol (third entry))]
       (format #true "mention: ~a ~a ~a~%"
               module-name symbol
               (case kind
                 [(unexported) "is defined here but not exported"]
                 [(ambiguous)
                  (format #false "is exported by ~{~a~^ and ~}"
                          (fourth entry))]
                 [else "could not be linked"]))))
   (reverse report)))

(define* (api sources
              #:optional (destination DEFAULT_DOC_PATH)
              (mermaid-command diagrams:DEFAULT_MERMAID_COMMAND)
              (gnuplot-command diagrams:DEFAULT_GNUPLOT_COMMAND)
              #:key (repository #false) (split #false))
  "Extract the API documentation of the given set of Guile Scheme
   modules.

  @strong{sources} (list of strings):
    Absolute or relative paths to Guile Scheme modules that compose
    the code whose API documentation will be extracted. These paths
    can lead to both Scheme files or Scheme directories. For example:

  @example
  (list «myproject/liby.scm»
        «myproject/liby»
        «myproject/libz.scm»
        «myproject/libz»)
  @end example

  @strong{destination} (string):
    Optional path to a directory where the final Texinfo files will be
    saved. If not provided, @var{DEFAULT_DOC_PATH} is used (see the
    module @ref{dokgen_commands}).  The diagrams the documentation holds
    are saved to a @file{diagrams} directory inside it.

  @strong{mermaid-command} (string):
    Optional command that draws a mermaid diagram, with @code{%i} standing
    for the diagram's source and @code{%o} for the path to write its image
    to.  An empty command draws nothing and uses the diagrams already in
    the destination.  With no image the source is written into the
    chapter, and the HTML the script presents draws it in the page.

  @strong{gnuplot-command} (string):
    Optional command that draws a gnuplot diagram, with @code{%i} standing
    for the script that sets the output file and loads the plot and
    @code{%o} for the path to write its image to.  An empty command draws
    nothing and uses the images already in the destination.

  @strong{repository} (string or @code{#false}):
    Base URL the recorded source paths hang from, such as
    @samp{https://github.com/owner/repo/blob/trunk}, so that the page can
    link a definition to the file it is written in.  Omitted, the page
    shows the path and the line without a link.

  @strong{split} (boolean):
    Whether the chapter is one file or an index of the module files
    beside it.  Split, @file{index.texi} holds the chapter's own node, its
    introduction, its map and one @@code{@@include} per module, and every
    module's section is @file{MODULE.texi} in the same directory: a change
    to one docstring is then a change to one file, which is what a
    reviewer of a pull request reads.

  @strong{Result}:
    The API documentation is saved to the @var{destination} directory,
    with an index of every module, section and name in
    @file{dokgen-index.json} beside it, so that a page of a split manual
    can search the whole chapter rather than only itself.  A docstring's
    @@code{} mention of a name the chapter documents is written as a
    reference to its definition, and every mention that cannot become one
    is reported as it is met."
  (let* [(module-names (module-names-of sources))
         (api-file-path (string-append destination
                                       file-name-separator-string
                                       DEFAULT_API_FILE_INDEX))
         (index-file-path (string-append destination
                                         file-name-separator-string
                                         DEFAULT_MANUAL_INDEX_FILE))]

    ;; The destination and the renderer are the same for every diagram in
    ;; the run, so they are set once here instead of being passed through
    ;; the templates that write the documentation.
    (parameterize [(diagrams:*diagram-destination* destination)
                   (diagrams:*mermaid-command* mermaid-command)
                   (diagrams:*gnuplot-command* gnuplot-command)]
      ;; A section draws its diagrams as it is written, so it is written
      ;; here, where the renderer the run was given is in place.  The names
      ;; the chapter documents are known before any of it is written, and
      ;; the mentions it cannot place are gathered as it is.
      (stexi:with-chapter-names
       (chapter-names module-names)
       (lambda ()
         (let [(result
                (stexi:with-mention-report
                 (lambda ()
                   (let* [(sections (map (lambda (module-name)
                                           (stexi:module-section module-name
                                                                 module-names))
                                         module-names))
                          (included (if split
                                        (write-sections! module-names
                                                         sections
                                                         destination)
                                        '()))]
                     (save (stexi->texi (stexi:api-chapter
                                         module-names
                                         sections
                                         #:included included))
                           api-file-path)
                     ;; One index of the whole chapter, because a page of a
                     ;; split manual can only see its own headings.
                     (save (stexi:manual-index-json
                            module-names
                            sections
                            (stexi:library-title module-names)
                            repository)
                           index-file-path))
                   #true)))]
           (report-mentions (second result)))))
      ;; The chapter is readable as it is; these two make it pleasant to
      ;; read in a browser, beside the Texinfo a manual can copy.
      (assets:write-assets! destination))

    (format #true "API documentation saved to ~a~%" destination)))

;;; THE PAGES A BROWSER READS

#| The chapter is the product, and a browser is one of the readers it has.
Texinfo brings its own renderer for that reader, so `html' is the wrapper a
project should not have to write twice: it generates the chapter, writes the
handful of lines of manual that make it a document, runs the renderer, and
puts the stylesheet, the script and the diagrams beside the pages, because
texi2any copies neither. |#

;; The directory the pages are written to, inside the destination the chapter
;; is written to: one command, one place a reader opens.
(define DEFAULT_SITE_DIRECTORY "html")
;; The manual the chapter is included in.  `dokgen html' writes it, so that a
;; project needs nothing hand-written before it has a page to read.
(define DEFAULT_MANUAL_FILE "manual.texi")
;; What a page reads that texi2any does not write beside it.
(define SITE_ASSETS '("dokgen.css" "dokgen.js" "dokgen-mermaid.js"
                      "dokgen-index.json"))

(define (texinfo-text text)
  "Return @var{text} as one line of Texinfo that says itself, not markup.

  @strong{text} (string):
    A title, from the command line or from a module name.

  @strong{Return value} (string):
    The same text with the three characters that open or close Texinfo
    markup doubled, and every line break turned into a space: a title is
    one line, and a name carrying an at sign is a name and not a command."
  (apply string-append
         (map (lambda (character)
                (case character
                  ((#\@) "@@")
                  ((#\{) "@{")
                  ((#\}) "@}")
                  ((#\newline #\return #\tab) " ")
                  (else (string character))))
              (string->list text))))

(define (manual-source title module-names)
  "Return a Texinfo manual of the API chapter of @var{module-names}.

  @strong{title} (string):
    What the manual is called, already escaped by @code{texinfo-text}.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents, in the order it documents them.

  @strong{Return value} (string):
    The smallest document Texinfo accepts, and the one page a split site
    opens on: a name, an encoding, a top node with the chapter in its menu,
    the module of each section as a link, and the chapter.  A site's entry
    page that holds nothing but a title is a page a reader leaves, which is
    why the top node carries the contents rather than an empty shell.
    Node validation is off where it is rendered, because a docstring may
    refer to a node of the manual this chapter normally sits in."
  (format #f "\\input texinfo
@setfilename index
@documentencoding UTF-8
@settitle ~a

@node Top
@top ~a

@menu
* ~a::
@end menu

@heading The modules
The chapter this manual holds documents the modules below, in the order it
documents them, each with the names it exports and the docstrings they
carry.

@itemize
~a
@end itemize

@include ~a

@bye
"
          title title stexi:CHAPTER_NODE
          (apply string-append
                 (map (lambda (module-name)
                        (format #f "@item @ref{~a,~a}~%"
                                (stexi:module-id module-name)
                                (texinfo-text (format #f "~a" module-name))))
                      module-names))
          DEFAULT_API_FILE_INDEX))

(define (texinfo-renderer)
  "Return the program that renders Texinfo to HTML, or @code{#false}.

  @strong{Return value} (string or @code{#false}):
    @command{texi2any}, or @command{makeinfo}, whichever is on the
    @code{PATH}: the two names are one program, and a machine that installs
    one of them has a renderer."
  (find diagrams:executable? '("texi2any" "makeinfo")))

(define (manual-head)
  "Return what a page needs in its head to be read the way the chapter is.

  @strong{Return value} (string):
    The chapter's own stylesheet, then the script that gives it an index,
    a filter and a light and a dark page.  They are named relative to the
    page, because that is where @code{copy-site-assets!} puts them."
  (string-append
   "<link rel=\"stylesheet\" href=\"dokgen.css\">"
   "<script src=\"dokgen.js\" defer></script>"))

(define* (manual-arguments manual site #:key (css "") (one-page #false))
  "Return the arguments that render @var{manual} into @var{site}.

  @strong{manual} (string):
    The Texinfo file the chapter was included in.

  @strong{site} (string):
    The directory the pages are written to.

  @strong{css} (string):
    A stylesheet the site already carries, such as the one every page of a
    parent site has; empty for none.  It is named before the chapter's own,
    so that dokgen draws the pages and the site names the colours.

  @strong{one-page} (boolean):
    Whether the whole manual is one page rather than one page per node.

  @strong{Return value} (list of strings):
    An argument list, so that no shell reads a path or a title.  Validation
    is off: a chapter documents modules whose docstrings refer to the manual
    they were written for."
  (append (list "--html" "--no-validate")
          (if one-page (list "--no-split") '())
          (list "-I" (dirname manual))
          (if (string-null? css) '() (list (string-append "--css-ref=" css)))
          (list "-c" (string-append "EXTRA_HEAD=" (manual-head))
                "-o" site
                manual)))

(define (copy-site-assets! destination site)
  "Put the files a page reads beside the pages in @var{site}.

  @strong{destination} (string):
    The directory the chapter and its assets were written to.

  @strong{site} (string):
    The directory the pages were rendered into.

  @strong{Result}:
    The stylesheet, the two scripts, the index of the whole manual and the
    diagrams are copied where the page names them.  texi2any copies none of
    them, and a page whose stylesheet is a directory away is a page read
    without one."
  (for-each (lambda (name)
              (let [(from (in-vicinity destination name))]
                (when (file-exists? from)
                  (system* "cp" from site))))
            SITE_ASSETS)
  (let [(diagrams (in-vicinity destination "diagrams"))]
    (when (file-exists? diagrams)
      (system* "cp" "-r" diagrams site))))

(define* (html sources
               #:key
               (destination DEFAULT_DOC_PATH)
               (title "")
               (css "")
               (one-page #false)
               (mermaid-command diagrams:DEFAULT_MERMAID_COMMAND)
               (gnuplot-command diagrams:DEFAULT_GNUPLOT_COMMAND)
               (repository #false))
  "Render the API documentation of @var{sources} as pages a browser reads.

  @strong{sources} (list of strings):
    Absolute or relative paths to Guile Scheme files and directories, as
    for @code{api}.

  @strong{destination} (string):
    The directory the chapter and its assets are written to, as for
    @code{api}.  The pages go in a @file{html} directory inside it, so that
    one command leaves the Texinfo a manual can include and the site a
    reader can open in the same place.

  @strong{title} (string):
    What the manual is called.  Empty takes the name the chapter gives the
    library, such as @samp{Sift API}.

  @strong{css} (string):
    A stylesheet the site already carries, named in every page before the
    chapter's own; empty for none.

  @strong{one-page} (boolean):
    Whether the whole manual is one page or one page per node.

  @strong{mermaid-command} (string):
    The renderer of the diagrams, as for @code{api}.

  @strong{gnuplot-command} (string):
    The renderer of the plots, as for @code{api}.

  @strong{repository} (string or @code{#false}):
    The base URL a definition's source links to, as for @code{api}.

  @strong{Return value} (string or @code{#false}):
    The page to open, or @code{#false} when no renderer is installed, which
    is what makes the caller exit non-zero: a site that was asked for and
    not written is not a success.  The chapter is written either way."
  (let [(renderer (texinfo-renderer))]
    (if (not renderer)
        (refuse "dokgen: no texi2any on the PATH, so no page was made; the chapter is still written by `dokgen api'~%")
        (let* [(manual (chapter! sources destination title mermaid-command
                                 gnuplot-command repository))
               (site (in-vicinity destination DEFAULT_SITE_DIRECTORY))
               (page (in-vicinity site "index.html"))]
          (unless (file-exists? site)
            (system* "mkdir" "-p" site))
          (if (zero? (apply system* renderer
                            (manual-arguments manual site
                                              #:css css
                                              #:one-page one-page)))
              (begin
                (copy-site-assets! destination site)
                (format #true "HTML documentation saved to ~a~%" page)
                page)
              (refuse "dokgen: ~a could not render ~a~%" renderer manual))))))

;;; THE FORMATS A DOCUMENT IS READ IN

#| The chapter is one extraction and several products: a page a browser
reads, a file a forge reads as Markdown or Org, a LaTeX document that
becomes paper.  Every one of them starts from the same chapter, so the work
is shared here and only the last step differs. |#

;; The directory a format's document is written to, inside the destination
;; the chapter is written to, and the file a reader opens first.
(define DOCUMENT_FORMATS
  '(("markdown" . "markdown")
    ("org" . "org")
    ("latex" . "latex")
    ("pdf" . "pdf")))

;; The programs that turn a LaTeX document into a PDF: whichever the machine
;; installed is the one `texi2any --pdf' will call.
(define TEX_PROGRAMS '("latex" "pdflatex" "xelatex" "lualatex"))

(define (refuse message . arguments)
  "Print MESSAGE to the error stream and return @code{#false}.

  A command that could not do what it was asked says so where a build
  reads it, and returns the answer the caller turns into an exit status."
  (apply format (current-error-port) message arguments)
  #false)

(define* (chapter! sources destination title mermaid-command gnuplot-command
                   repository)
  "Write the chapter of SOURCES and the manual that includes it.

  @strong{sources} (list of strings):
    The Scheme files and directories to document.

  @strong{destination} (string):
    The directory the chapter and the manual are written to.

  @strong{title} (string):
    What the manual is called; empty takes the name of the library.

  @strong{mermaid-command}, @strong{gnuplot-command} (strings):
    The renderers of the diagrams, as for @code{api}.

  @strong{repository} (string or @code{#false}):
    The base URL a definition's source links to, as for @code{api}.

  @strong{Return value} (string):
    The path of the manual, which is what a program that reads Texinfo is
    pointed at."
  (let* [(modules (module-names-of sources))
         (manual (in-vicinity destination DEFAULT_MANUAL_FILE))]
    (api sources destination mermaid-command gnuplot-command
         #:repository repository)
    (save (manual-source
           (texinfo-text (if (string-null? title)
                             (stexi:library-title modules)
                             title))
           modules)
          manual)
    manual))

(define (export-prose! sources destination format-name)
  "Write one document per module of SOURCES, and the index that links them.

  @strong{sources} (list of strings):
    The Scheme files and directories to document.

  @strong{destination} (string):
    The directory the documents are written to; they go in a directory of
    their own, named after the format, inside it.

  @strong{format-name} (string):
    @samp{markdown} or @samp{org}.

  @strong{Return value} (string):
    The index a reader opens first."
  (let* [(modules (module-names-of sources))
         (markdown? (string=? format-name "markdown"))
         (directory (in-vicinity destination
                                 (or (assoc-ref DOCUMENT_FORMATS format-name)
                                     format-name)))
         (index (in-vicinity directory
                             (format #f "index.~a"
                                     (if markdown? "md" "org"))))]
    (for-each (lambda (module-name)
                (save (if markdown?
                          (prose:module-markdown module-name)
                          (prose:module-org module-name))
                      (in-vicinity directory
                                   (prose:document-name module-name
                                                        format-name))))
              modules)
    (save (if markdown?
              (prose:index-markdown modules)
              (prose:index-org modules))
          index)
    (format #true "~a documentation saved to ~a~%"
            (if markdown? "Markdown" "Org")
            index)
    index))

(define* (export-documentation sources
                               #:key
                               (format-name "markdown")
                               (destination DEFAULT_DOC_PATH)
                               (title "")
                               (repository #false)
                               (mermaid-command diagrams:DEFAULT_MERMAID_COMMAND)
                               (gnuplot-command diagrams:DEFAULT_GNUPLOT_COMMAND))
  "Write the API documentation of @var{sources} in another format.

  @strong{sources} (list of strings):
    Absolute or relative paths to Guile Scheme files and directories, as
    for @code{api}.

  @strong{format-name} (string):
    @samp{markdown} and @samp{org} write one document per module beside an
    index that links them; @samp{latex} writes the chapter as the LaTeX
    document @command{texi2any} reads; @samp{pdf} renders that document
    with the TeX the machine has installed.

  @strong{destination} (string):
    The directory the documents are written to, @var{DEFAULT_DOC_PATH} by
    default.  Each format gets a directory of its own inside it, so the
    Texinfo a manual includes, the pages of @code{html} and the documents
    here can sit beside each other.

  @strong{title} (string):
    What the manual is called, as for @code{html}.

  @strong{repository} (string or @code{#false}):
    The base URL a definition's source links to, as for @code{api}.

  @strong{mermaid-command}, @strong{gnuplot-command} (strings):
    The renderers of the diagrams, which @samp{latex} and @samp{pdf} read
    from the chapter they render.

  @strong{Return value} (string or @code{#false}):
    The file a reader opens first, or @code{#false} when the format is not
    one this program writes, or when the program that would write it is not
    installed -- in which case nothing is written, because a document that
    looks built and is not is worse than one that says why."
  (cond
   [(not (assoc-ref DOCUMENT_FORMATS format-name))
    (refuse "dokgen: ~a is not a format; write one of ~{~a~^, ~}~%"
            format-name (map car DOCUMENT_FORMATS))]
   [(member format-name '("markdown" "org"))
    (export-prose! sources destination format-name)]
   [else
    (let [(renderer (texinfo-renderer))]
      (cond
       [(not renderer)
        (refuse "dokgen: no texi2any on the PATH, so no ~a document was made~%"
                format-name)]
       [(and (string=? format-name "pdf")
             (not (any diagrams:executable? TEX_PROGRAMS)))
        (refuse "dokgen: no TeX on the PATH, so no PDF was made; export the LaTeX document and run it where a TeX is installed~%")]
       [else
        (let* [(manual (chapter! sources destination title mermaid-command
                                 gnuplot-command repository))
               (directory (in-vicinity destination
                                       (assoc-ref DOCUMENT_FORMATS format-name)))
               (file (in-vicinity directory
                                  (if (string=? format-name "latex")
                                      "index.tex"
                                      "index.pdf")))]
          (system* "mkdir" "-p" directory)
          (if (zero? (apply system*
                            renderer
                            (append (if (string=? format-name "latex")
                                        (list "--latex")
                                        (list "--pdf"))
                                    (list "--no-validate" "-I" destination
                                          "-o" file manual))))
              (begin
                (format #true "~a documentation saved to ~a~%"
                        (if (string=? format-name "latex") "LaTeX" "PDF")
                        file)
                file)
              (refuse "dokgen: ~a could not render ~a~%" renderer manual)))]))]))

;;; THE REFERENCES A CHAPTER MAKES

#| A docstring may point at a node this run generates, at a node of the
manual the chapter is included in, at another manual, or at nothing at all.
The first two are promises somebody keeps, and the last is the one kind of
disagreement `dokgen check' can see before a reader does: the vision's first
promise is that the manual cannot disagree with the code, and a reference to
a node nobody documents is exactly that disagreement.

The nodes are read from the chapter this run would write rather than guessed
from the naming scheme, so a reference is answered by what a reader would
find.  A reference that names another manual by its Info file is left alone:
dokgen cannot read a manual it was not given, and a correct reference to one
is not an error. |#

(define (attribute node key)
  "Return the value of KEY in the attribute list of the stexi NODE, or #false.

  @strong{node} (stexi):
    A node of a documentation string, as @code{texi-fragment->stexi}
    returns it.

  @strong{key} (symbol):
    @code{name}, @code{node}, @code{info-file} and @code{manual} are the
    ones a reference or an anchor is read for."
  (let* [(head (and (pair? node) (pair? (cdr node)) (cadr node)))
         (pairs (and (pair? head) (eq? (car head) '%) (cdr head)))]
    (and=> (and pairs (assq key pairs)) cadr)))

(define (walk-stexi node visit)
  "Call VISIT on every pair of the stexi NODE, and return what it collected.

  The walk is over the pairs rather than over the nodes alone, because a
  reference keeps its target in an attribute list, which is itself a list of
  pairs."
  (if (not (pair? node))
      '()
      (let [(found (visit node))]
        (append (if found (list found) '())
                (walk-stexi (car node) visit)
                (walk-stexi (cdr node) visit)))))

(define (generated-name node)
  "Return the node or anchor NODE declares, or @code{#false}."
  (and (memq (car node) '(node anchor))
       (attribute node 'name)))

(define (reference-target node)
  "Return the node NODE refers to, or @code{#false}.

  A reference that names another manual -- an Info file or a printed
  manual -- is not answered here: dokgen can read only the manual it was
  given, and a reference into a manual it does not have is not a gap in
  this one."
  (and (memq (car node) '(ref xref pxref))
       (not (or (attribute node 'info-file) (attribute node 'manual)))
       (attribute node 'node)))

(define (chapter-sections module-names)
  "Return the section of every module of MODULE-NAMES, with nothing drawn.

  A diagram is not drawn here: @code{check} only reads, so the destination
  a diagram would be written to is left unset and the source stands in its
  place."
  (parameterize [(diagrams:*diagram-destination* #false)]
    (map (lambda (module-name)
           (stexi:module-section module-name module-names))
         module-names)))

(define (texinfo-names file)
  "Return the nodes and anchors the Texinfo FILE names.

  @strong{file} (string or @code{#false}):
    The manual the chapter is included in, or @code{#false} when the
    chapter is included in nothing dokgen can read.

  @strong{Return value} (list of strings):
    Every name @@code{@@node} and @@code{@@anchor} give, read from the file
    as it is written: the manual is the promise the chapter keeps, and this
    reads the promise rather than rendering it."
  (if (not file)
      '()
      (let [(text (call-with-input-file file get-string-all))]
        (append (matches-in "@node +([^,\n]+)" text)
                (matches-in "@anchor\\{([^}]*)\\}" text)))))

(define (matches-in pattern text)
  "Return the first group of every match of PATTERN in TEXT, trimmed."
  (let loop [(at 0) (found '())]
    (let [(match (string-match pattern text at))]
      (if (not match)
          (reverse found)
          (loop (match:end match)
                (cons (string-trim-both (match:substring match 1)) found))))))

(define (unresolved-references module-names manual)
  "Return the references the docstrings of MODULE-NAMES make to nothing.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents.

  @strong{manual} (string or @code{#false}):
    The Texinfo file the chapter is included in, whose nodes and anchors a
    docstring may refer to.

  @strong{Return value} (list of pairs):
    Every reference that points at neither a node this run generates nor a
    node of @var{manual}, as the module it is written in and the node it
    names, so that the report says which file to open."
  (let* [(sections (chapter-sections module-names))
         (known (append (list stexi:CHAPTER_NODE)
                        (append-map (lambda (section)
                                      (remove not (walk-stexi section
                                                              generated-name)))
                                    sections)
                        (texinfo-names manual)))]
    (append-map
     (lambda (module-name section)
       (map (lambda (target) (cons module-name target))
            (remove (lambda (target) (member target known))
                    ;; A docstring is read twice -- once in the overview of
                    ;; the module and once under the definition -- and a
                    ;; reference is one promise however often it is read.
                    (delete-duplicates
                     (remove not (walk-stexi section reference-target))))))
     module-names
     sections)))

(define* (check sources #:key (manual #false))
  "Report the names SOURCES leave undocumented, and the references they
make to nodes nothing documents.

  @strong{sources} (list of strings):
    Absolute or relative paths to Scheme files and directories, as for
    @code{api}.

  @strong{manual} (string or @code{#false}):
    The Texinfo file the chapter is included in, such as
    @file{manual/main.texi}, whose nodes and anchors a docstring may refer
    to.  Omitted, a reference to a node of that manual is reported too: it
    is a node nothing dokgen was given documents.

  @strong{Return value} (integer):
    The number of names and references reported, so that the caller
    decides what a gap means for the exit status.  A @var{manual} that
    cannot be read is reported and counted: a check that answered half its
    question would be a check nobody could trust."
  (if (and manual (not (file-exists? manual)))
      (begin
        (refuse "dokgen: ~a is not a file, so a reference it would answer is unknown~%"
                manual)
        1)
      (let* [(module-names (module-names-of sources))
             (gaps (append-map
                    (lambda (module-name)
                      (map (lambda (symbol)
                             (cons module-name symbol))
                           (data:undocumented-symbols
                            (resolve-interface module-name))))
                    module-names))
             (dangling (unresolved-references module-names manual))]
        (for-each (lambda (entry)
                    (format #true "undocumented: ~a ~a~%"
                            (car entry) (cdr entry)))
                  gaps)
        (for-each (lambda (entry)
                    (format #true "reference: ~a ~a~%"
                            (car entry) (cdr entry)))
                  dangling)
        (let [(gap (+ (length gaps) (length dangling)))]
          (if (zero? gap)
              (format #true "dokgen: every exported procedure and macro is documented, and every reference resolves~%")
              (format #true "dokgen: ~a gap~a~%" gap (if (= gap 1) "" "s")))
          gap))))

(define (display-name path)
  "Return @var{path} as a reader would write it: relative to where dokgen ran.

  @strong{path} (string):
    An absolute path.

  @strong{Return value} (string):
    The path without the current directory in front of it when it is
    inside the current directory, and the whole path otherwise."
  (let [(here (string-append (getcwd) file-name-separator-string))]
    (if (string-prefix? here path)
        (substring path (string-length here))
        path)))

(define (named name statistics)
  "Return @var{statistics} with @var{name} as its name.

  @strong{name} (string):
    What a reader calls the file.

  @strong{statistics} (alist):
    What @code{(dokgen stats) analyze-file} returned for it.

  @strong{Return value} (alist):
    The same counts, named the way the reader wrote the path."
  (acons 'name name
         (filter (lambda (entry) (not (eq? (car entry) 'name))) statistics)))

(define (measured-history history files)
  "Return HISTORY with the churn of only the files FILES names.

  A commit that touches the sources touches other things as well, and a
  table headed ``the files that change most'' should name the files the
  chapter measured.  The authors stay as git reported them: they are the
  people who wrote these files, whichever file of a commit they edited.

  @strong{history} (alist or @code{#false}):
    What @code{(dokgen stats) git-stats} returned.

  @strong{files} (list of alists):
    The measured files, named as @code{analyze-file} names them.

  @strong{Return value} (alist or @code{#false}):
    The history, with its @code{files} entry filtered."
  (let [(names (map (lambda (file) (assoc-ref file 'name)) files))]
    (and history
         (acons 'files
                (filter (lambda (entry) (member (car entry) names))
                        (assoc-ref history 'files))
                history))))

(define (documentation-coverage module-names)
  "Return how many exported names MODULE-NAMES document, and how many there are.

  @strong{module-names} (list of lists of symbols):
    The modules to inspect.

  @strong{Return value} (pair):
    @code{(documented . exported)}, counting procedures and macros: they
    are the names that can carry a documentation string."
  (fold (lambda (module-name seed)
          (let* [(interface (resolve-interface module-name))
                 (groups (data:group-api-objects interface))
                 (exported (+ (length (or (assoc-ref groups "procedures") '()))
                              (length (or (assoc-ref groups "macros") '()))))
                 (undocumented (length (data:undocumented-symbols interface)))]
            (cons (+ (car seed) (- exported undocumented))
                  (+ (cdr seed) exported))))
        '(0 . 0)
        module-names))

(define (module-coverage module-names)
  "Return what each of MODULE-NAMES documents, one row per module.

  @strong{module-names} (list of lists of symbols):
    The modules to inspect, in the order a reader meets them.

  @strong{Return value} (list of lists):
    One row per module: its name, how many of its procedures and macros
    carry a documentation string, how many it exports, and the names left
    without one.  The counts are the ones @code{undocumented-symbols}
    reports, so the table and @code{dokgen check} cannot disagree."
  (map (lambda (module-name)
         (let* [(interface (resolve-interface module-name))
                (groups (data:group-api-objects interface))
                (exported (+ (length (or (assoc-ref groups "procedures") '()))
                             (length (or (assoc-ref groups "macros") '()))))
                (gaps (data:undocumented-symbols interface))]
           (list module-name (- exported (length gaps)) exported gaps)))
       module-names))

(define* (stats sources #:optional (destination DEFAULT_DOC_PATH))
  "Measure the tree SOURCES hold and write its statistics chapter.

  @strong{sources} (list of strings):
    Absolute or relative paths to Scheme files and directories, as for
    @code{api}.

  @strong{destination} (string):
    Optional path to a directory where the Texinfo chapter will be saved.
    If not provided, @var{DEFAULT_DOC_PATH} is used.  The chapter is named
    @file{stats.texi}, so that a manual can include it beside the API
    chapter @code{api} writes.

  @strong{Result}:
    The statistics are saved to the @var{destination} directory, and the
    numbers a reader of a terminal wants are printed."
  (let* [(tree (source-tree sources))
         (parent (first tree))
         (files (second tree))
         (module-names (begin
                         (add-to-load-path parent)
                         (map (lambda (file)
                                (data:file-path->module-name file parent))
                              files)))
         (measured (map (lambda (file)
                          (named (display-name file) (stats:analyze-file file)))
                        files))
         (totals (stats:project-stats measured))
         (coverage (documentation-coverage module-names))
         (history (measured-history (stats:git-stats parent) measured))
         (statistics `((totals . ,totals)
                       (coverage . ,coverage)
                       (module-coverage . ,(module-coverage module-names))
                       (modules . ,(length module-names))
                       (git . ,history)))
         (path (string-append destination
                              file-name-separator-string
                              DEFAULT_STATS_FILE_INDEX))]

    (save (stexi->texi (stexi:stats-chapter statistics)) path)
    (assets:write-assets! destination)

    (format #true "~a files, ~a modules, ~a lines of code, ~a decision points~%"
            (length files) (length module-names)
            (assoc-ref totals 'code) (assoc-ref totals 'decisions))
    (format #true "~a of ~a exported names documented~%"
            (car coverage) (cdr coverage))
    (when history
      (format #true "~a commits by ~a author~a, the last on ~a~%"
              (assoc-ref history 'commits)
              (length (assoc-ref history 'authors))
              (if (= 1 (length (assoc-ref history 'authors))) "" "s")
              (assoc-ref history 'last)))
    (format #true "Statistics saved to ~a~%" destination)))
