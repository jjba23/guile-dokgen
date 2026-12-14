;; guile-dokgen --- the Texinfo (stexi) template
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

#| This module defines procedures that structure
@ref{dokgen_data, API data} as @emph{stexi} (symbolic texinfo),
which can later be translated into Texinfo and integrated with the rest
of the Texinfo documentation of a given software project. |#

;;; Code:

(define-module (dokgen templates stexi)
  #:use-module (dokgen data)
  #:use-module (dokgen diagrams)
  #:use-module (dokgen utils)
  #:use-module (ice-9 format)
  #:use-module (ice-9 regex)
  #:use-module (ice-9 session)
  #:use-module (ice-9 string-fun)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-13)
  #:use-module (texinfo)
  #:use-module (texinfo reflection)
  #:export (api-binding
            api-chapter
            CHAPTER_NODE
            docstring->stexi
            library-title
            manual-index
            manual-index-json
            module-dependency-graph
            module-id
            module-map-graph
            module-map-source
            module-description
            module-overview
            module-section
            procedure-parameters
            stats-chapter
            with-chapter-names
            with-documenting-module
            with-mention-report))


;;; HELPERS

;; The names the chapter documents, each with the modules that export it, so
;; that a docstring can point at one.  A name no module exports is not in the
;; table, and a name two modules export is in it twice, because prose is not
;; the place to guess between them.
(define *chapter-names* (make-parameter '()))

;; The module whose docstring is being read, so that a mention of a name it
;; keeps to itself can be told apart from code that is no name at all.
(define *documenting-module* (make-parameter #false))

;; The mentions that could not become a reference, gathered as the chapter is
;; written and reported when it is done.
(define *mention-report* (make-parameter '()))

(define (with-chapter-names names thunk)
  "Call THUNK with NAMES as the names the chapter documents.

  A docstring written inside THUNK turns a mention of one of them into a
  reference to its definition.

  @strong{names} (list):
    An alist of the exported names, each with the modules that export it,
    as @code{(name module ...)}, so that a name two modules export is in
    the table twice rather than resolved by a guess.

  @strong{thunk} (procedure):
    What writes the chapter.

  @strong{Return value} (anything):
    What THUNK returns."
  (parameterize ((*chapter-names* names))
    (thunk)))

(define (with-documenting-module module-name thunk)
  "Call THUNK with MODULE-NAME as the module whose prose is being written.

  The module is what tells a mention of a name it keeps to itself from
  code that is no name at all, so that only the first is reported.

  @strong{module-name} (list of symbols):
    For example: @code{'(mylib amodule)}.

  @strong{thunk} (procedure):
    What writes the module's prose.

  @strong{Return value} (anything):
    What THUNK returns."
  (parameterize ((*documenting-module* module-name))
    (thunk)))

(define (with-mention-report thunk)
  "Call THUNK and return what it returned with the mentions it could not link.

  @strong{thunk} (procedure):
    What writes the chapter.

  @strong{Return value} (list):
    What THUNK returned, and the mentions it gathered, each as the kind
    that stopped it, the module it is written in and the name it spells."
  (parameterize ((*mention-report* '()))
    (list (thunk) (*mention-report*))))

(define (record-mention! kind module-name symbol . rest)
  "Remember that SYMBOL, in the prose of MODULE-NAME, could not be linked.

  @strong{kind} (symbol):
    @code{unexported} when the module defines it but does not export it,
    @code{ambiguous} when more than one module of the chapter exports it.

  @strong{module-name} (list of symbols):
    The module whose documentation the mention is written in.

  @strong{symbol} (symbol):
    The name the mention spells.

  @strong{rest} (list):
    The modules that export it, when more than one does."
  (*mention-report* (cons (append (list kind module-name symbol) rest)
                          (*mention-report*))))

(define (name-shaped? text)
  "Return @code{#true} when TEXT could be the name of a binding.

  @strong{text} (string):
    The content of an @@code{} mention.  A name is one word of the
    characters a Scheme identifier holds, so @@code{#true} and
    @@code{maak docs} are not names and are left as they are."
  (and (< 0 (string-length text))
       (string-match "^[a-zA-Z_+*/<>=?!][a-zA-Z0-9_+*/<>=?!.:-]*$" text)
       #true))

(define (mention-modules symbol)
  "Return the modules of the chapter that export SYMBOL, if any."
  (let [(entry (assq symbol (*chapter-names*)))]
    (and entry (cdr entry))))

(define (linked-mention modules symbol text)
  "Return TEXT as a reference to the definition of SYMBOL in MODULES."
  `(ref (% (node ,(binding-id (car modules) symbol))
           (name ,text))))

(define (mention-stexi text)
  "Return an @@code{} mention of TEXT as the node that means the most.

  A mention of a name the chapter documents becomes a reference to its
  definition, a mention of a name two modules export is left as code and
  reported, and a mention of a name the module keeps to itself is reported
  as a promise the chapter cannot keep.  Anything else is code, and
  silent."
  (let* [(module-name (*documenting-module*))
         (symbol (and (name-shaped? text) (string->symbol text)))
         (modules (and symbol (mention-modules symbol)))]
    (cond
     [modules
      (cond
       [(null? (cdr modules)) (linked-mention modules symbol text)]
       [else
        (record-mention! 'ambiguous module-name symbol modules)
        (list 'code text)])]
     [(and symbol module-name
           (memq symbol (module-defined-names module-name)))
      (record-mention! 'unexported module-name symbol)
      (list 'code text)]
     [else (list 'code text)])))

(define (link-mentions node)
  "Return NODE with every mention of a documented name made a reference."
  (cond
   [(not (pair? node)) node]
   [(and (eq? (car node) 'code)
         (= 2 (length node))
         (string? (cadr node)))
    (mention-stexi (cadr node))]
   [else (map link-mentions node)]))

(define (module-id module-name)
  "Return the name MODULE-NAME is known by in a node or an anchor.

  Texinfo's Info reader is confused by a colon, a comma and a period in a
  node name, so the parts of a module name are joined with an underscore:
  @code{(dokgen cli)} becomes @code{dokgen_cli}."
  (string-join (map symbol->string module-name) "_"))

; The node the API chapter is written at, which is what a trail and an
; index link to.
(define CHAPTER_NODE "API")

(define (first-sentence text)
  "Return the first sentence of TEXT, so a list of them reads as a list.

  @strong{text} (string):
    A documentation string, or one line of one.

  @strong{Return value} (string):
    The text up to its first period followed by a space, or its first
    line, whichever comes first."
  (let* [(line (string-trim (car (string-split (or text "") #\newline))))
         (period (string-contains line ". "))]
    (if (and period (> period 0))
        (substring line 0 (+ period 1))
        line)))

(define (summary value)
  "Return one line saying what the API object VALUE is.

  @strong{value} (anything):
    An object exported by a module.

  @strong{Return value} (string):
    Its first sentence when it has documentation, so that the overview of
    a module is the module's own words and not a second description that
    could disagree with them."
  (define (documented documentation fallback)
    (let [(sentence (first-sentence documentation))]
      (if (string-null? sentence) fallback sentence)))
  (cond
   [(parameter? value) "A parameter object."]
   [(macro? value) (documented (procedure-documentation (macro-transformer value))
                               "An undocumented macro.")]
   [(procedure? value) (documented (procedure-documentation value)
                                   "An undocumented procedure.")]
   [(record-type? value) "A record type."]
   [(record? value) (format #f "A record of the type ~a."
                            (record-type-name (record-type-descriptor value)))]
   [else "A variable."]))

(define (binding-id module-name name)
  "Return the anchor id of the binding NAME that MODULE-NAME exports.

  @strong{module-name} (list of symbols):
    The module the object belongs to.

  @strong{name} (symbol):
    The name it is exported under.

  @strong{Return value} (string):
    The identifier @code{api-binding} anchors it with, so that the
    overview and the definition cannot name it differently."
  (string-append (module-id module-name) "_" (symbol->string name)))

(define (summary-stexi value)
  "Return the summary of VALUE as the stexi nodes that read it.

  The summary is the object's own sentence, so it carries the Texinfo the
  docstring wrote: @code{@@var} and @code{@@code} are parsed here and not
  printed as they stand.

  @strong{value} (anything):
    An object exported by a module.

  @strong{Return value} (list of stexi):
    The nodes of its first sentence, or the sentence itself when it does
    not parse."
  (let [(text (summary value))]
    (catch #t
      (lambda () (cdr (texi-fragment->stexi (string-append text "\n"))))
      (lambda _ (list text)))))

(define (module-overview objects module-name)
  "Return the module's exported objects as a list a reader can skim.

  @strong{objects} (alist):
    The API objects grouped by kind, as @code{group-api-objects} returns
    them.

  @strong{module-name} (list of symbols):
    The module they belong to, so that every name links to its own
    definition.

  @strong{Return value} (stexi):
    An @code{@@itemize} of the names with the sentence that documents
    each, which is what a reader looking for one of them scans first."
  (let [(entry (lambda (object)
                 `(item (ref (% (node ,(binding-id module-name (car object)))
                                (name ,(symbol->string (car object)))))
                        " \u2014 "
                        ,@(summary-stexi (cdr object))
                        "\n")))]
    `(*fragment*
      (subsection "Overview")
      (itemize ,@(append-map (lambda (group) (map entry (cdr group)))
                             objects)))))

(define (docstring->stexi docstring owner)
  "Return DOCSTRING as a list of stexi nodes.

  A mermaid or gnuplot diagram the documentation carries is rendered, and
  OWNER names what the documentation belongs to, so that each diagram it
  holds gets a file of its own.

  @strong{docstring} (string):
    The documentation string of a procedure or a macro, or the commentary
    of a module.

  @strong{owner} (string):
    The name of the documented object.

  @strong{Return value} (list of stexi):
    The nodes of the documentation, in the order they are written."
  (link-mentions
   (append-map
    (lambda (block)
      (if (eq? (car block) 'diagram)
          (diagram-stexi (second block) (third block) owner)
          ;; NOTE: Append newline to avoid parsing error.  The error occurs
          ;; when parsing verbatim commands.  See the reproducer in
          ;; test/veritas/unit/stexi-spec.scm for more info.
          (cdr (texi-fragment->stexi (string-append (cdr block) "\n")))))
    (diagram-blocks (unindent docstring)))))


;;; TEMPLATES

(define (source-anchor-id module-name name)
  "Return the anchor that marks the source of NAME in MODULE-NAME.

  @strong{module-name} (list of symbols):
    The module the object belongs to.

  @strong{name} (symbol):
    The name it is exported under.

  @strong{Return value} (string):
    The name of the anchor, which the script beside the chapter looks for
    to turn a definition's source into a panel a reader opens."
  (format #f "dk_source_~a_~a" (module-id module-name) (symbol->string name)))

(define (source-stexi name module-name)
  "Return the source of NAME as the nodes that let a reader reveal it.

  Both are ordinary Texinfo: an @@code{@@anchor} the script looks for, and
  an @@code{@@example} holding the form.  A reader whose browser runs no
  script still reads the code, and Info and print output show it under the
  definition it belongs to.

  @strong{name} (symbol):
    The name the module exports.

  @strong{module-name} (list of symbols):
    The module it belongs to.

  @strong{Return value} (list of stexi):
    The nodes of the source, or the empty list when no file holds the form
    that defines it.  @ref{dokgen_data, (dokgen data)} says what that
    leaves out."
  (let [(source (definition-source module-name name))
        (location (definition-location module-name name))]
    (if source
        (append
         (list `(anchor (% (name ,(source-anchor-id module-name name))))
               ;; Texinfo wants an anchor on a line of its own.
               "\n"
               `(example ,source))
         ;; Where the form is written, so a reader can open the file and a
         ;; page can link to it.  It stays plain Texinfo: the panel the
         ;; page builds turns the path into a link when it knows where the
         ;; repository is.
         (if location
             (list `(para "Source: "
                          ,(format #f "~a:~a"
                                   (file-path->display (car location))
                                   (cdr location))))
             '()))
        '())))

(define (file-path->display file)
  "Return FILE as a reader's path: relative when it sits under the current
   directory, absolute when it does not."
  (let* [(cwd (getcwd))
         (prefix (string-append cwd file-name-separator-string))]
    (if (string-prefix? prefix file)
        (substring file (string-length prefix))
        file)))

(define* (api-binding name value module-name #:key (source? #true))
  "Return the API binding name-value as an stexi fragment.

  @strong{name} (symbol):
    The name of the binding. For example, the name of a variable,
    the name of a procedure, etc.

  @strong{value} (anything):
    Any kind of object. For example, a string, a list, a procedure, a
    record, etc.

  @strong{module-name} (list of symbols):
    The name of the module where the binding is defined. For example:
    @code{'(mylib amodule)}.

  @strong{source?} (boolean):
    Whether the fragment carries the anchor the page hangs the source on,
    and the source itself.  A rendering that is not a page of a manual --
    a Markdown file, an Org file -- leaves both out, because a reader of
    prose did not ask for the form a procedure is written with.

  @strong{Return value} (stexi):
    An stexi fragment that documents the @var{value}."
  (with-documenting-module
   module-name
   (lambda ()
     (let* [(name-string (symbol->string name))
            (anchor-id (string-append (module-id module-name)
                                      "_"
                                      name-string))
            (definition
             (cond
              [(macro? value) (macro name value)]
              ;; NOTE: Parameter detection must come before procedure
              ;; detection because parameters are ambiguous objects: they
              ;; are both parameters and procedures, and we want to render
              ;; them as the former.
              [(parameter? value) (parameter name value)]
              [(procedure? value) (procedure name value)]
              [(record-type? value) (record-type name value)]
              [(record? value) (record-variable name value)]
              [else
               (variable name value)]))]

       (if source?
           `(*fragment*
             (anchor (% (name ,anchor-id)))
             ;; Texinfo wants an anchor on a line of its own.
             "\n"
             ;; The source goes inside the definition, where the page keeps it
             ;; with the docstring rather than after the card.
             ,(append definition (source-stexi name module-name)))
           `(*fragment* ,definition))))))


(define (definition-node? node)
  "Return @code{#true} when NODE is one of the definition forms."
  (and (pair? node)
       (memq (car node) '(deffn defmac defvr deftp))))

(define (count-definitions node)
  "Return how many definition nodes NODE holds, at any depth."
  (cond
   [(definition-node? node) 1]
   [(pair? node) (+ (count-definitions (car node))
                    (count-definitions (cdr node)))]
   [else 0]))

(define (counted number thing)
  "Return NUMBER with THING beside it, in the singular or the plural."
  (format #f "~a ~a~a" number thing (if (= number 1) "" "s")))

(define (and-list strings)
  "Return STRINGS with commas between them and `and' before the last."
  (cond
   [(null? strings) ""]
   [(null? (cdr strings)) (car strings)]
   [else (string-append (string-join (drop-right strings 1) ", ")
                        " and " (last strings))]))

(define (api-kind-counts sections)
  "Return how many names of each kind the chapter documents.

  @strong{sections} (list of stexi):
    The module sections of an API chapter.

  @strong{Return value} (alist):
    Pairs of a subsection title and the number of definitions it holds,
    such as @code{((Procedures . 22) (Variables . 15))}.  The
    @code{Overview} subsection lists links and not definitions, so it is
    left out."
  (define (subsection-counts node)
    "Return the kind-count pairs of every subsection under NODE.

    A module subsection is a @code{subsection} marker followed by the
    definitions it introduces, all inside one @code{*fragment*}; the
    marker is a heading, not their parent."
    (cond
     [(and (pair? node) (eq? (car node) '*fragment*))
      (let [(marker (find (lambda (child)
                            (and (pair? child)
                                 (eq? (car child) 'subsection)))
                          (cdr node)))]
        (if marker
            (let [(kind (second marker))]
              (if (string=? kind "Overview")
                  '()
                  (list (cons kind
                              (count-definitions
                               (filter (lambda (child)
                                         (not (eq? child marker)))
                                       (cdr node)))))))
            (append-map subsection-counts (cdr node))))]
     [(pair? node) (append-map subsection-counts node)]
     [else '()]))
  (fold (lambda (entry counts)
          (let* [(kind (car entry))
                 (number (cdr entry))
                 (known (find (lambda (count)
                                (string=? (car count) kind))
                              counts))]
            (if known
                (map (lambda (count)
                       (if (string=? (car count) kind)
                           (cons kind (+ (cdr count) number))
                           count))
                     counts)
                (cons entry counts))))
        '()
        (append-map subsection-counts sections)))

(define (api-kind-summary sections)
  "Return a sentence saying what kinds of names the chapter documents.

  @strong{sections} (list of stexi):
    The module sections of an API chapter.

  @strong{Return value} (string or @code{#false}):
    A sentence such as @code{They are 22 procedures and 15 variables.},
    or @code{#false} when the sections hold no definitions yet."
  (let* [(counts (api-kind-counts sections))
         (kinds '("Procedures" "Macros" "Parameters" "Record Types" "Variables"))
         (labels (filter-map
                  (lambda (kind)
                    (let [(entry (find (lambda (count)
                                        (string=? (car count) kind))
                                      counts))]
                      (and entry
                           (counted (cdr entry)
                                    (string-drop-right (string-downcase kind) 1)))))
                  kinds))]
    (and (pair? labels)
         (string-append " They are " (and-list labels) "."))))

(define (library-name module-names)
  "Return the name every module of MODULE-NAMES starts with, or @code{#false}.

  The first symbol of a module name is what a reader calls the library:
  @code{(dokgen cli)} and @code{(dokgen data)} are modules of @code{dokgen}.
  Modules that do not agree on one are a set of modules and not a library,
  so the chapter says so instead of inventing a name."
  (let [(prefixes (delete-duplicates (map car module-names)))]
    (and (= (length prefixes) 1)
         (symbol->string (car prefixes)))))

(define (library-title module-names)
  "Return the title the chapter is given: the library it documents.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents.

  @strong{Return value} (string):
    The name the modules share with its first letter upcased and
    @samp{ API} after it, so a reader arrives at @samp{Sift API} and not
    at the @samp{API} every reference calls itself; @samp{API} when the
    modules share no name."
  (let [(name (library-name module-names))]
    (if (or (not name) (string-null? name))
        "API"
        (string-append (string-upcase (substring name 0 1))
                       (substring name 1)
                       " API"))))

(define (api-introduction module-names sections)
  "Return the paragraph that opens the chapter.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents.

  @strong{sections} (list of stexi):
    The sections that document them, counted so the first sentence says how
    much is in the chapter.

  @strong{Return value} (stexi):
    A paragraph naming the library and how much of it is documented.  The
    chapter used to list its modules here, which is what the HTML already
    puts in the table of contents beside the page; a reader who opens the
    chapter now learns what it is instead of meeting the same list twice."
  (let* [(name (library-name module-names))
         (head (if name
                   `("The API reference for " (code ,name) ": ")
                   '("The API reference for this library: ")))
         (counts (format #f "~a and ~a, generated from the source and the docstrings in it."
                         (counted (length module-names) "module")
                         (counted (count-definitions sections) "exported name")))
         (kinds (api-kind-summary sections))]
    `(para ,@head ,counts ,(or kinds "")
           "  Every module has a section of its own and every name links to its
definition; the index filters all of them.")))

(define (module-name-counts grouped-api-objects)
  "Return the sentence counting what a module section documents, or @code{#f}.

  @strong{grouped-api-objects} (list of pairs):
    The module's objects grouped by kind, as @code{group-api-objects}
    returns them.

  @strong{Return value} (string or @code{#f}):
    For example: this section documents 3 names: 2 procedures and 1
    variable.  A module that exports nothing gets @code{#f}: there is
    nothing to count, and a sentence saying so is noise."
  (let* [(total (let count [(groups grouped-api-objects)]
                  (if (null? groups)
                      0
                      (+ (length (cdar groups)) (count (cdr groups))))))
         (kinds (map (lambda (group)
                       (counted (length (cdr group))
                                (string-downcase
                                 (string-drop-right (car group) 1))))
                     grouped-api-objects))]
    (and (> total 0)
         (format #f "This section documents ~a: ~a."
                 (counted total "name")
                 (and-list kinds)))))

(define (count-coupling thunk)
  "Return the length of what @var{thunk} returns, or @code{#f} if it fails.

  The map counts how many modules each module draws on and is drawn on
  by.  A chapter written about code that is not in the load path can
  still be rendered, and a table that is only orientation should not
  stop it, so an unreadable module is marked rather than raised over."
  (catch #t
    (lambda () (length (thunk)))
    (lambda arguments #f)))

(define (coupling-cell count)
  "Return @var{count} as a table cell, or @code{?} when it could not be read."
  (if count (number->string count) "?"))

(define (module-namespace module-name)
  "Return the namespace @var{module-name} sits in, or @code{#false}.

  @strong{module-name} (list of symbols):
    A module the chapter documents, for example
    @code{(sift checkers base)}.

  @strong{Return value} (list of symbols or @code{#false}):
    Every part of the name but the last, so that @code{(sift checkers
    base)} sits in @code{(sift checkers)}.  @code{#false} for a name of
    two parts, which has no namespace to sit in: a library of
    @code{(depslib base)} and @code{(depslib uses)} is not one box."
  (and (> (length module-name) 2) (drop-right module-name 1)))

(define (module-map-source module-names edges)
  "Return the Mermaid source of the map of @var{module-names}.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents, in the order they are documented.

  @strong{edges} (list of pairs):
    Every pair is a module and a module it draws on, both from
    @var{module-names}.

  @strong{Return value} (string):
    A @code{graph LR} of every module and every arrow, with the modules
    that share a namespace drawn inside one box: at forty modules a flat
    row of nodes and arrows is a hairball, and a box per namespace is the
    shape a reader can hold.  A namespace of one module is left out of a
    box, because a box around a single node is a line.  The picture names
    itself for a reader who cannot see it, which costs two lines and is
    the only description a screen reader gets of it."
  (let* [(ids (map (lambda (index) (format #f "m~a" index))
                   (iota (length module-names))))
         (id-of (lambda (module-name)
                  (list-ref ids
                            (list-index (lambda (candidate)
                                          (equal? candidate module-name))
                                        module-names))))
         (namespaces (delete-duplicates
                      (delete #false (map module-namespace module-names))))
         (members (lambda (namespace)
                    (filter (lambda (module-name)
                              (equal? (module-namespace module-name) namespace))
                            module-names)))
         ;; A box is drawn where more than one module sits in it.
         (boxes (filter (lambda (namespace) (> (length (members namespace)) 1))
                        namespaces))
         (node (lambda (module-name)
                 (format #f "  ~a[~a]" (id-of module-name)
                         (mermaid-label (format #f "~a" module-name)))))
         (boxed (lambda (namespace index)
                  (append
                   (list (format #f "  subgraph n~a[~a]" index
                                 (mermaid-label
                                  (string-join (map symbol->string namespace) " "))))
                   (map (lambda (module-name) (format #f "  ~a" (node module-name)))
                        (members namespace))
                   (list "  end"))))
         (loose (map node
                     (filter (lambda (module-name)
                               (not (member (module-namespace module-name) boxes)))
                             module-names)))
         (arrows (map (lambda (edge)
                        (format #f "  ~a --> ~a"
                                (id-of (car edge)) (id-of (cdr edge))))
                      edges))]
    (string-join (append (list "graph LR"
                               (format #f "  accTitle: Every module and what it draws on")
                               (format #f "  accDescr: ~a and ~a, drawn from a module to the ones it draws on."
                                       (counted (length module-names) "module")
                                       (counted (length edges) "arrow")))
                         (append-map boxed boxes (iota (length boxes)))
                         loose
                         arrows
                         (list "%% dokgen-map"))
                 "\n")))

(define (module-map-graph module-names)
  "Return a Mermaid graph of every documented module and its edges.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents, in the order they are documented.

  @strong{Return value} (string):
    A @code{graph LR} whose nodes are every module and whose arrows point
    from a module to the modules it draws on: the whole shape of the
    library in one picture, which is what a reader of a library of forty
    modules wants before choosing one to open.  The source carries a
    marker the script reads, so the map is drawn at its own size and
    scrolled rather than shrunk until its labels are gone."
  (module-map-source
   module-names
   (append-map (lambda (module-name)
                 (map (lambda (dependency) (cons module-name dependency))
                      (module-dependencies module-name module-names)))
               module-names)))

(define (module-map-diagram module-names)
  "Return the stexi that draws the whole library, or @code{'()}.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents.

  @strong{Return value} (list of stexi):
    A sentence and the map of every module, or the empty list when the
    modules cannot be read: a chapter written about code that is not in
    the load path still renders, and the map is orientation rather than
    content."
  (let [(source (catch #t
                  (lambda () (module-map-graph module-names))
                  (lambda arguments #f)))]
    (if source
        (append
         (list '(para "Every module and what it draws on: the shape of the
library in one picture, before opening any one of them.  A module many arrows
point at is the one the rest is built on."))
         (diagram-stexi "mermaid" source "API"))
        '())))

(define (module-map module-names sections)
  "Return the stexi that maps the chapter's modules, or @code{'()}.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents, in the order they are documented.

  @strong{sections} (list of stexi):
    The section of each module, in the same order, which is where the
    map reads how many names each module documents.

  @strong{Return value} (list of stexi):
    A heading, a sentence and a table of every module with its name count
    and its coupling, or the empty list when there is no section to
    count.  The table is written the way the statistics chapter writes
    its own, so that a reader meets one kind of table in the manual."
  (if (or (null? sections)
          (not (= (length module-names) (length sections))))
      '()
      (let* [(rows (map (lambda (name section)
                          (list (format #f "~a" name)
                                (number->string (count-definitions section))
                                (coupling-cell
                                 (count-coupling
                                  (lambda ()
                                    (module-dependencies name module-names))))
                                (coupling-cell
                                 (count-coupling
                                  (lambda ()
                                    (module-dependents name module-names))))))
                        module-names
                        sections))
             (table (padded-rows
                     (cons '("module" "names" "draws on" "used by") rows)))]
        `((heading "The modules at a glance")
          (para "Every module, how many names it documents, and how many
modules it draws on and is drawn on by.  A module the others draw on is the
one to read first.")
          ,@(module-map-diagram module-names)
          (example ,table)))))

(define* (api-chapter module-names sections #:key (included '()))
  "Return a library API as an stexi chapter.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents, in the order they are documented.

  @strong{sections} (list of stexi):
    A list where every item is an stexi section.

  @strong{included} (list of stexi):
    What the chapter ends with, when the sections are written beside it
    and read from there: one @@code{@@include} per module.  Empty, the
    sections themselves are the end of the chapter.  Either way the whole
    of them is what the map counts, so a chapter split for a reviewer
    reads the same as one written in a file.

  @strong{Return value} (stexi):
    A chapter documenting a library's API, titled after the library and
    opening with a sentence about what it documents so that a reader knows
    what the page is before meeting its first definition."
  `(*fragment*
    (c (% (all "NOTE: Autogenerated documentation. Do not edit manually.")))
    (node (% (name ,CHAPTER_NODE)))
    (chapter ,(library-title module-names))
    ,(api-introduction module-names sections)
    (heading "How to read this reference")
    (enumerate
     (item "The chapter opens with a map of every module and what it draws
on, so the shape of the library is in one place.  Every module also has a
section of its own; open it in the index, or with the menu button on a
phone.\n")
     (item "A module section opens with a graph of the modules it draws on
and the modules that draw on it, with the same modules listed under it as
links, then its exported names and a one-line summary of each.  Follow a
name to its definition, where its signature, its category and the docstring
sit together.\n")
     (item "A definition can show the code it is written with: open " (code "Source")
" under the docstring to read the form the module holds, coloured like the
Scheme it is.\n")
     (item "To find a name across the whole API, press " (code "/") " and type
in the index filter: a name is found by any of its letters in order, so "
(code "dcc") " finds " (code "dokgen_005fcli_005fcall") ".\n")
     (item "To move from one definition to the next, press " (code "j") " and "
(code "k") "; press " (code "t") " to return to the top of the page.\n"))
    (heading "A generated chapter")
    (para "This chapter is generated from the source and the docstrings beside
it.  To correct a definition, change the source or its docstring and rebuild
the manual; an edit to this page is lost.")
    ,@(module-map module-names sections)
    ,@(if (null? included) sections included)))


;;; THE INDEX OF THE WHOLE MANUAL

#| A split manual gives every module a page of its own, and the index the
script builds is the page's: on (sift checkers base) it knows that module and
nothing else.  So the build writes one index of the whole chapter beside it,
and the page reads it when a reader searches, which is what makes a name on
the other side of the manual a keystroke away. |#

(define (section-entries module-name section)
  "Return the name entries of SECTION, which documents MODULE-NAME.

  @strong{module-name} (list of symbols):
    The module the section documents.

  @strong{section} (stexi):
    The section, whose definitions carry their kind and their name.

  @strong{Return value} (list of alists):
    One entry for every definition, with the anchor the page gives it."
  (define (walk node)
    (cond
     [(null? node) '()]
     [(and (pair? node) (eq? (car node) 'deffn))
      (let* [(attributes (and (pair? (cdr node))
                              (pair? (cadr node))
                              (eq? (car (cadr node)) '%)
                              (cadr node)))
             (field (lambda (key)
                      (let [(pair (and attributes (assq key (cdr attributes))))]
                        (and pair (cadr pair)))))
             (name (field 'name))
             (category (field 'category))]
        (if name
            (list `((kind . "name")
                    (label . ,name)
                    (category . ,(or category "Name"))
                    (node . ,(module-id module-name))
                    (anchor . ,(binding-id module-name
                                           (string->symbol name)))))
            '()))]
     [(pair? node) (append (walk (car node)) (walk (cdr node)))]
     [else '()]))
  (walk section))

(define (manual-index module-names sections chapter-title)
  "Return every chapter, module and name in the manual as one list.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents, in the order it documents them.

  @strong{sections} (list of stexi):
    Their sections, in the same order.

  @strong{chapter-title} (string):
    What the chapter is called, so that a reader searching from a module
    page can be offered the way home.

  @strong{Return value} (list of alists):
    The chapter, then every module section, then every definition, each
    with the node and the anchor a link needs.  The order is the order of
    the manual, which is what makes previous and next meaningful."
  (append
   (list `((kind . "chapter")
           (label . ,chapter-title)
           (node . ,CHAPTER_NODE)))
   (map (lambda (module-name section)
          `((kind . "section")
            (label . ,(format #f "~a" module-name))
            (node . ,(module-id module-name))
            (names . ,(count-definitions section))))
        module-names
        sections)
   (append-map (lambda (module-name section)
                 (section-entries module-name section))
               module-names
               sections)))

(define (json-string text)
  "Return TEXT as a JSON string, quotes included."
  (string-append
   "\""
   (with-output-to-string
     (lambda ()
       (string-for-each
        (lambda (character)
          (cond
           [(char=? character #\") (display "\\\"")]
           [(char=? character #\\) (display "\\\\")]
           [(char=? character #\newline) (display "\\n")]
           [(char=? character #\tab) (display "\\t")]
           [(char=? character #\return) (display "\\r")]
           [(char<? character #\space)
            (format #t "\\u~4,'0x" (char->integer character))]
           [else (display character)]))
        text)))
   "\""))

(define (json-field pair)
  "Return one alist pair as a JSON member."
  (format #f "~s: ~a"
          (symbol->string (car pair))
          (if (number? (cdr pair))
              (number->string (cdr pair))
              (json-string (cdr pair)))))

(define (json-entry entry)
  "Return one index entry as a JSON object, indented."
  (format #f "  {~a}" (string-join (map json-field entry) ", ")))

(define (manual-index-json module-names sections chapter-title repository)
  "Return the manual's index as JSON, for the page to read.

  @strong{module-names} (list of lists of symbols):
    The modules the chapter documents.

  @strong{sections} (list of stexi):
    Their sections, in the same order.

  @strong{chapter-title} (string):
    What the chapter is called.

  @strong{repository} (string or @code{#false}):
    The base URL source paths hang from, such as
    @samp{https://github.com/owner/repo/blob/trunk}, or @code{#false} when
    the manual is not published anywhere the source can be read.

  @strong{Return value} (string):
    One JSON object holding the repository, when there is one, and every
    entry the page searches.  It is written beside the chapter, so that a
    page can read it from any directory of a split manual."
  (let [(entries (manual-index module-names sections chapter-title))]
    (string-append
     "{\n"
     (if repository
         (format #f "  \"repository\": ~a,\n" (json-string repository))
         "")
     "  \"entries\": [\n"
     (string-join (map json-entry entries) ",\n")
     "\n  ]\n}\n")))

(define (mermaid-label text)
  "Return @var{text} as a Mermaid label between quotes.

  A module name carries the parentheses and dashes Mermaid reads as
  syntax, so every label is quoted; a quote of its own is written as the
  entity Mermaid understands."
  (string-append "\""
                 (string-replace-substring
                  (string-replace-substring text "\\" "\\\\")
                  "\"" "&quot;")
                 "\""))

(define* (module-dependency-graph module-name dependencies
                                  #:optional (dependents '()))
  "Return a Mermaid graph of @var{module-name}, its uses and its users.

  @strong{module-name} (list of symbols):
    The module the graph is about.

  @strong{dependencies} (list of lists of symbols):
    The modules it draws on, as @code{module-dependencies} returns them.

  @strong{dependents} (list of lists of symbols):
    The modules that draw on it, as @code{module-dependents} returns
    them.  They are drawn with dotted arrows coming in, so that the two
    directions of a dependency read apart at a glance.

  @strong{Return value} (string):
    A @code{graph LR} whose first node is the module, solid arrows to
    what it draws on and dotted arrows from what draws on it, so a reader
    follows the page to the modules it is built from and to the modules
    that are built from it."
  (let* [(nodes (append (list module-name) dependencies dependents))
         (ids (map (lambda (index) (format #f "m~a" index))
                   (iota (length nodes))))
         (definitions (map (lambda (id node)
                             (format #f "  ~a[~a]" id
                                     (mermaid-label (format #f "~a" node))))
                           ids nodes))
         (uses (map (lambda (index) (format #f "  m0 --> m~a" index))
                    (iota (length dependencies) 1)))
         (used (map (lambda (index) (format #f "  m~a -.-> m0" index))
                    (iota (length dependents)
                          (+ 1 (length dependencies)))))]
    (string-join (append (list "graph LR") definitions uses used) "\n")))

(define (module-links-stexi module-names)
  "Return @var{module-names} as cross-references to their own sections.

  @strong{module-names} (list of lists of symbols):
    The modules a dependency graph names.

  @strong{Return value} (list of stexi):
    The modules as links, separated the way a sentence lists them, so
    that the diagram stays a picture a reader can look at while the list
    under it is the way in.  A diagram cannot be clicked, and a reader
    who cannot see it would otherwise have to find the module in the
    index."
  (define (link module-name)
    "Return MODULE-NAME as a reference to its section."
    `(ref (% (node ,(module-id module-name))
             (name ,(format #f "~a" module-name)))))
  (let loop [(remaining module-names)]
    (cond
     [(null? remaining) '()]
     [(null? (cdr remaining)) (list (link (car remaining)))]
     [(null? (cddr remaining))
      (append (list (link (car remaining)) " and ")
              (loop (cdr remaining)))]
     [else
      (append (list (link (car remaining)) ", ")
              (loop (cdr remaining)))])))

(define (module-dependency-stexi module-name documented)
  "Return the stexi that draws what @var{module-name} draws on and has drawn on it.

  @strong{module-name} (list of symbols):
    The module whose dependencies are drawn.

  @strong{documented} (list of lists of symbols):
    The modules the chapter documents, so that the graph points at
    sections a reader can open.

  @strong{Return value} (list of stexi):
    A sentence and the diagram, or the empty list when no documented
    module draws on this one and this one draws on none of them: a leaf
    that announces it has no leaves is noise, and a graph of one node is
    not a graph."
  (let* [(dependencies (module-dependencies module-name documented))
         (dependents (module-dependents module-name documented))
         (caption (cond [(and (pair? dependencies) (pair? dependents))
                         "This module draws on the modules below, and they draw on it.  A solid arrow points from a module to the one it draws on."]
                        [(pair? dependencies)
                         "This module draws on the modules below."]
                        [else
                         "The modules below draw on this one."]))]
    (if (and (null? dependencies) (null? dependents))
        '()
        (append
         (list `(para ,caption))
         (diagram-stexi "mermaid"
                        (module-dependency-graph module-name dependencies
                                                 dependents)
                        (module-id module-name))
         ;; The graph is a picture; these are the doors.
         (if (pair? dependencies)
             (list `(para "Draws on: "
                          ,@(module-links-stexi dependencies) "."))
             '())
         (if (pair? dependents)
             (list `(para "Drawn on by: "
                          ,@(module-links-stexi dependents) "."))
             '())))))

(define (module-description module-name)
  "Return the module's commentary or description as stexi.

  @strong{module-name} (list of symbols):
    For example: @code{'(mylib amodule)}.

  @strong{Return value} (stexi):
    An stexi fragment."
  (let* [(commentary (module-commentary module-name))
         ;; FIXME: Ignore delimiters, capture the comment only.
         ;; Maybe "(?<=#\|\s)(.*)(?=\s\|#$)" but the ? of lookahead and
         ;; look behind makes the regex invalid in Guile...
         (comment-regex ".*#\\|\\s(.*)\\s\\|#.*$")  ; TODO: Improve regex.
         (block-commentary (string-match comment-regex commentary))
         (text (if block-commentary
                   (match:substring block-commentary 1)
                   commentary))]

    (with-documenting-module
     module-name
     (lambda () `(*fragment* ,@(docstring->stexi text (module-id module-name)))))))


(define (module-documentation module-api grouped-api-objects)
  "Return the paragraph that names a module's undocumented exports.

  @strong{module-api} (interface):
    The module's public interface, as @code{resolve-interface} returns it.

  @strong{grouped-api-objects} (alist):
    What @code{group-api-objects} returned for the same interface.

  @strong{Return value} (stexi or @code{#false}):
    A paragraph naming the procedures and macros the module exports
    without a documentation string, counted against every name that could
    carry one, so a reader sees the gap where it is rather than in a
    report from another command.  @code{#false} when there is no gap: a
    module that documents everything says nothing."
  (let* [(gaps (undocumented-symbols module-api))
         (names (+ (length (or (assoc-ref grouped-api-objects
                                          "procedures")
                               '()))
                   (length (or (assoc-ref grouped-api-objects "macros")
                               '()))))]
    (and (pair? gaps)
         `(para ,(format #f "~a of ~a names ~a no docstring: "
                         (length gaps)
                         names
                         (if (= 1 (length gaps)) "has" "have"))
                ,@(let loop [(rest gaps)]
                    (if (null? rest)
                        '()
                        (append (list `(code ,(symbol->string (car rest))))
                                (if (null? (cdr rest))
                                    '()
                                    (cons ", " (loop (cdr rest)))))))
                "."))))

(define* (module-section module-name #:optional (documented (list module-name)))
  "Return the module documentation as an stexi section.

  @strong{module-name} (list of symbols):
    For example: @code{'(mylib amodule)}.

  @strong{documented} (list of lists of symbols):
    The modules the chapter documents, which is what the dependency
    graph may point at.  It holds @var{module-name} alone by default, so
    a section rendered on its own draws no graph rather than arrows to
    sections that do not exist.

  @strong{Return value} (stexi):
    A section documenting a module's API: its description, the modules it
    draws on, an overview of the names it exports and their definitions."
  (let* [(module-api (resolve-interface module-name))
         (grouped-api-objects (group-api-objects module-api))
         (counts (module-name-counts grouped-api-objects))
         (node-name (module-id module-name))]

    `(*fragment*
      (node (% (name ,node-name)))
      (section ,(format #f "~a" module-name))
      ,@(if counts (list `(para ,counts)) '())
      ,@(let [(coverage (module-documentation module-api grouped-api-objects))]
          (if coverage (list coverage) '()))
      ,(module-description module-name)
      ,@(module-dependency-stexi module-name documented)
      ,(module-overview grouped-api-objects module-name)

      ,@(map
         (lambda (group)
           (let [(kind (first group))
                 (objects (cdr group))]
             (module-subsection kind objects module-name)))
         grouped-api-objects))))


(define (module-subsection kind objects module-name)
  "Return an stexi subsection listing API objects of the given
  @var{kind}.

  @strong{kind} (string):
    Any of the kinds defined by the procedure @code{group-api-objects}
    from the module @code{(dokgen data)}.

  @strong{objects} (alist):
    Association list of API objects of the given @var{kind}. Every key
    is the symbol identifying an object, and every value is the object
    itself (a procedure, a macro, a record, etc.).

  @strong{module-name} (list of symbols):
    The name of the module where the @var{objects} are defined. For
    example: @code{'(mylib amodule)}.

  @strong{Return value} (stexi):
    An stexi subsection."
  `(*fragment*
    (subsection ,(string-capitalize kind))

    ,@(map
       (lambda (object)
         (let [(key (first object))
               (value (cdr object))]
           (api-binding key value module-name)))
       objects)))


(define (macro name value)
  "Return the macro represented by name-value as an stexi definition.

  @strong{name} (symbol):
    The name of the macro (its keyword part).

  @strong{value} (syntax transformer):
    The other part of the macro, its syntax transformer.

  @strong{Return value} (stexi):
    An stexi @code{@@defmac} definition."
  (let [(name-string (symbol->string name))
        (transformer (macro-transformer value))]

    `(defmac
       (% (name ,name-string)
          (arguments ,(procedure-parameters transformer)))
       ,@(docstring->stexi (if (procedure-documentation transformer)
                               (procedure-documentation transformer)
                               "Undocumented macro.")
                           name-string))))


(define (parameter name value)
  "Return the parameter represented by name-value as an stexi definition.

  @strong{name} (symbol):
    The name of the parameter.

  @strong{value} (anything):
    Any kind of object. For example, a string, a number, a list, etc.

  @strong{Return value} (stexi):
    An stexi @code{@@defvr} definition."
  (let [(name-string (symbol->string name))]

    `(defvr
       (% (category "Parameter") (name ,name-string))
       (para "Default value:")
       (verbatim ,(format #f "~s" (value))))))


(define (procedure name value)
  "Return the procedure represented by name-value as an stexi
  definition.

  @strong{name} (symbol):
    The name of the procedure.

  @strong{value} (procedure):
    The procedure.

  @strong{Return value} (stexi):
    An stexi @code{@@deffn} definition."
  (let [(name-string (symbol->string name))]

    `(deffn
       (% (category "Procedure")
          (name ,name-string)
          (arguments ,(procedure-parameters value)))
       ,@(docstring->stexi (if (procedure-documentation value)
                               (procedure-documentation value)
                               "Undocumented procedure.")
                           name-string))))


(define (procedure-parameters proc)
  "Return the parameters of the given procedure as a string.

  @strong{proc} (procedure):
    A procedure object.

  @strong{Return value} (string):
    A string listing the names of all the required, optional, keyword,
    and rest of parameters of the procedure. Default values for optional
    and keyword parameters are not included."
  ;; Helper.
  (define (symbol-or-pair->string obj)
    "Return OBJ, a symbol or a pair, as it is written in source code."
    (format #f "~s" obj))
  (define (keyword->string keyword)
    "Return the name of the KEYWORD parameter, ignoring its default."
    (format #f "~a" (car keyword)))
  ;; Main body.
  (let* [(parameters (procedure-arguments proc))
         (required-params (assoc-ref parameters 'required))
         (optional-params (assoc-ref parameters 'optional))
         (keyword-params (assoc-ref parameters 'keyword))
         (arbitrary-keys? (assoc-ref parameters 'allow-other-keys?))
         (rest-param (assoc-ref parameters 'rest))]

    (string-join
     (append
      (map symbol->string required-params)
      (if (null? optional-params)
          (list)
          (cons "OPT:"
                (map symbol-or-pair->string optional-params)))
      (if (null? keyword-params)
          (list)
          (cons "KEY:" (map keyword->string keyword-params)))
      (if arbitrary-keys?
          (list "[arbitrary keys]")
          (list))
      (if rest-param
          (list "." (symbol->string rest-param))
          (list)))
     " ")))


(define (comma-list nodes)
  "Return NODES with a comma and a space between them."
  (if (null? nodes)
      '()
      (cons (first nodes)
            (append-map (lambda (node) (list ", " node)) (cdr nodes)))))

(define (fields-sentence fields)
  "Return the words that name FIELDS, a record's fields."
  (if (null? fields)
      '(" no fields.")
      `(,(format #f " ~a: " (counted (length fields) "field"))
        ,@(comma-list (map (lambda (field)
                             `(code ,(symbol->string field)))
                           fields))
        ".")))

(define (record-type name value)
  "Return the record type represented by name-value as an stexi
  definition.

  @strong{name} (symbol):
    The name of the record type.

  @strong{value} (record-type descriptor):
    A representation of a record type.

  @strong{Return value} (stexi):
    An stexi @code{@@deftp} definition."
  (let [(name-string (symbol->string name))]

    `(deftp
       (% (category "Record type")
          (name ,name-string)
          (attributes))
       (para "This record type has"
             ,@(fields-sentence (record-type-fields value))))))


(define (record-variable name value)
  "Return the variable represented by name-value as an stexi definition.

  @strong{name} (symbol):
    The name of the variable holding a record.

  @strong{value} (record):
    A record.

  @strong{Return value} (stexi):
    An stexi @code{@@defvar} definition."
  (let* [(name-string (symbol->string name))
         (descriptor (record-type-descriptor value))
         (type-name (record-type-name descriptor))
         (record-fields (record-type-fields descriptor))]

    `(defvar
       (% (name ,name-string))
       (para "This is a record of the type "
             (code ,(symbol->string type-name)) ", with"
             ,@(fields-sentence record-fields)))))


(define (variable name value)
  "Return the variable represented by name-value as an stexi definition.

  @strong{name} (symbol):
    The name of the variable.

  @strong{value} (anything):
    Any kind of object. For example, a string, a number, a list, etc.

  @strong{Return value} (stexi):
    An stexi @code{@@defvr} definition.  A string too long to read in a
    page is described by its length instead of printed: the stylesheet
    and the script are values of exported variables, and printing all of
    them would bury every other definition in the manual."
  (let [(name-string (symbol->string name))]

    `(defvr
       (% (category "Variable") (name ,name-string))
       ,(if (and (string? value) (> (string-length value) 400))
            `(para "The value is a string of "
                   (code ,(number->string (string-length value)))
                   " characters, too long to print here.")
            `(verbatim ,(format #f "~s" value))))))


;;; STATISTICS

(define (at-most count items)
  "Return the first COUNT of ITEMS, or all of them when there are fewer."
  (if (or (<= count 0) (null? items))
      '()
      (cons (first items) (at-most (- count 1) (cdr items)))))

(define (padded-rows rows)
  "Return ROWS as text whose columns line up.

  @strong{rows} (list of lists of strings):
    A table, without a header: the first row names the columns and the
    rest are its lines.

  @strong{Return value} (string):
    The rows, one per line, with every column as wide as its widest cell
    and two spaces between columns.  A monospaced block is what Texinfo
    renders the same way in a browser, in Info and in print, which is what
    a table of numbers needs."
  (let* [(widths (fold (lambda (row widths)
                         (map (lambda (cell width) (max (string-length cell) width))
                              row widths))
                       (map string-length (first rows))
                       (cdr rows)))
         (line (lambda (row)
                 (string-trim-right
                  (string-join (map (lambda (cell width)
                                      (string-pad-right cell (+ width 2)))
                                    row widths)
                               ""))))]
    (string-join (map line rows) "\n")))

(define (file-table files)
  "Return the FILES as lines of a table, largest first.

  @strong{files} (list of alists):
    What @code{(dokgen stats) analyze-file} returns for each file.

  @strong{Return value} (string):
    The name, the lines of code, the lines of comment and the decision
    points of each file."
  (padded-rows
   (cons '("file" "code" "comment" "decisions")
         (map (lambda (file)
                (list (assoc-ref file 'name)
                      (number->string (assoc-ref file 'code))
                      (number->string (assoc-ref file 'comment))
                      (number->string (assoc-ref file 'decisions))))
              files))))

(define (cost-table entries)
  "Return ENTRIES as lines of a table of who or what cost how much.

  @strong{entries} (list of triples):
    A name and the lines added and removed under it.

  @strong{Return value} (string):
    The name, what it added, what it removed and the two added up."
  (padded-rows
   (cons '("name" "added" "removed" "changed")
         (map (lambda (entry)
                (list (first entry)
                      (number->string (second entry))
                      (number->string (third entry))
                      (number->string (+ (second entry) (third entry)))))
              entries))))

(define (size-table totals files modules)
  "Return the size of the tree as lines of a table.

  @strong{totals} (alist):
    What @code{(dokgen stats) project-stats} returned.

  @strong{files} (list of alists):
    The measured files, one per row of the table that counts them.

  @strong{modules} (integer):
    How many modules the files make.

  @strong{Return value} (string):
    The rows a reader scans first: how much there is of everything.  It is
    a monospaced block and not a @code{@@table} because Texinfo wants a
    heading on every item of one, and because every other table in the
    chapter is monospaced already."
  (padded-rows
   `(("size" "")
     ("files" ,(number->string (length files)))
     ("modules" ,(number->string (or modules 0)))
     ("lines of code" ,(number->string (assoc-ref totals 'code)))
     ("lines of comment" ,(number->string (assoc-ref totals 'comment)))
     ("blank lines" ,(number->string (assoc-ref totals 'blank)))
     ("bytes" ,(number->string (assoc-ref totals 'bytes)))
     ("decision points" ,(number->string (assoc-ref totals 'decisions))))))

(define (coverage-table rows)
  "Return the documentation coverage of every module as lines of a table.

  @strong{rows} (list of lists):
    One row per module: its name, the names it documents, the names it
    exports, and the ones left without documentation.

  @strong{Return value} (string):
    A table whose columns line up, headed so that a reader knows what the
    numbers count."
  (padded-rows
   (cons '("module" "names" "documented" "missing")
         (map (lambda (row)
                (let* [(name (first row))
                       (documented (second row))
                       (exported (third row))
                       (gaps (fourth row))]
                  (list (format #f "~a" name)
                        (number->string exported)
                        (number->string documented)
                        (number->string (length gaps)))))
              rows))))

(define (stats-chapter statistics)
  "Return the statistics of a project as an stexi chapter.

  @strong{statistics} (alist):
    What @code{(dokgen commands) stats} measured and counted:
    @code{totals} from @code{(dokgen stats) project-stats}, the
    @code{coverage} of the exported names, the number of @code{modules},
    and @code{git}, the history or @code{#false} when the tree has none.

  @strong{Return value} (stexi):
    A chapter describing the tree: its size, where its code sits, how much
    of its API is documented, who wrote it and what churns."
  (let* [(totals (assoc-ref statistics 'totals))
         (files (assoc-ref totals 'files))
         (coverage (assoc-ref statistics 'coverage))
         (documented (car coverage))
         (exported (cdr coverage))
         (modules (assoc-ref statistics 'modules))
         (module-coverage (or (assoc-ref statistics 'module-coverage) '()))
         (git (assoc-ref statistics 'git))
         (churn (and git (assoc-ref git 'files)))
         (percentage
          (and (> exported 0) (* 100 (exact->inexact (/ documented exported)))))]
    `(*fragment*
      (c (% (all "NOTE: Autogenerated documentation. Do not edit manually.")))
      (node (% (name "Statistics")))
      (chapter "Statistics")
      (para "This chapter is written by " (command "dokgen stats")
            " from the tree itself, so it says what the code is rather than
what someone remembers it to be.")
      ,@(if git
            `((para "It describes the tree at commit "
                    (code ,(assoc-ref git 'commit)) ", on "
                    ,(assoc-ref git 'last) "."))
            '((para "The tree carries no git history this run could read, so
the chapter reports no authors and no churn.")))

      (section "Size")
      (example ,(size-table totals files modules))

      (section "The largest files")
      (para "The files with the most code in them, with the lines of comment
and the decision points that sit beside it.")
      (example ,(file-table files))

      (section "Documentation")
      (para ,(if percentage
                 (format #f "~a of the ~a exported procedures and macros have a documentation string (~a%)."
                         documented exported (inexact->exact (round percentage)))
                 "The tree exports no procedure or macro, so there is nothing to document."))

      ,@(if (pair? module-coverage)
            `((section "Which modules are documented")
              (para "The procedures and macros every module exports, and how
many of them carry a documentation string.  A name left over is a gap
" (command "dokgen check") " reports.")
              (example ,(coverage-table module-coverage)))
            '())

      ,@(if (and git (pair? churn))
            `((section "Authors")
              (para "The people the repository's history names, with the
lines they added and removed.")
              (example ,(cost-table (assoc-ref git 'authors)))

              (section "The files that change most")
              (para "The files among those measured that the history touched
most: the ones where a change costs the most to review.")
              (example ,(cost-table (at-most 10 churn)))

              (para "The repository holds "
                    ,(number->string (assoc-ref git 'commits))
                    " commits, the first on "
                    ,(assoc-ref git 'first) "."))
            '())

      (para "A decision point is an " (code "if") ", " (code "cond") ", "
            (code "case") ", " (code "when") ", " (code "unless") " or "
            (code "do") " in the code.  It counts shapes and not paths, and
it grades nothing: a file with many of them is a file that branches
often."))))
