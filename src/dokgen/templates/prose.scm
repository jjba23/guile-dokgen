;; guile-dokgen --- the chapter said as prose
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

#| A module's documentation is Texinfo, and Texinfo is the product.  Not
every reader has a browser or an Info reader, though: a project that
publishes its reference on a forge, in a wiki or beside a README wants the
same words as Markdown or as Org.  This module writes them, from the stexi
the chapter is built out of, so a second format is a rendering of the same
extraction and not a second extractor.

A format is a @dfn{syntax} here: the few ways Markdown and Org disagree --
how a heading, an inline code span, emphasis, a link, a list, a quotation
and a block of code are spelled.  Everything else is one walk over the
stexi nodes, so a shape of docstring added to the chapter reaches every
format at once. |#

;;; Code:

(define-module (dokgen templates prose)
  #:declarative? #false                 ; Because it loads modules.
  #:use-module (dokgen data)
  #:use-module (dokgen diagrams)
  #:use-module ((dokgen templates stexi) #:prefix stexi:)
  #:use-module (ice-9 format)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-13)
  #:export (document-name
            index-markdown
            index-org
            module-markdown
            module-org))


;;; CONSTANTS

;; What a document of each format is called, and what a reader's tool reads
;; it as.
(define DOCUMENT_EXTENSIONS '(("markdown" . "md") ("org" . "org")))


;;; SYNTAX

#| The walk asks the syntax how a thing is spelled; these are the answers,
and a headline that says how the two differ is the whole of the difference
between the formats. |#

(define (heading syntax level text)
  "Return TEXT as the heading LEVEL of SYNTAX, on a line of its own."
  (format #f "~a ~a~%~%"
          (make-string level (if (eq? syntax 'markdown) #\# #\*))
          text))

(define (longest-run text character)
  "Return the length of the longest run of CHARACTER in TEXT."
  (let loop [(index 0) (run 0) (best 0)]
    (if (>= index (string-length text))
        best
        (if (char=? (string-ref text index) character)
            (loop (+ 1 index) (+ 1 run) (max best (+ 1 run)))
            (loop (+ 1 index) 0 best)))))

(define (code-span syntax text)
  "Return TEXT as an inline code span of SYNTAX.

  Markdown has no escape inside a span, so the fence is made longer than
  the longest run of backticks the text holds, and padded when the text
  starts or ends with one.  Org picks the one character of ~ and = the
  text does not carry, and leaves the text alone when it carries both."
  (if (eq? syntax 'markdown)
      (let* [(fence (make-string (+ 1 (longest-run text #\`)) #\`))
             (pad (if (or (string-prefix? "`" text)
                          (string-suffix? "`" text))
                      " "
                      ""))]
        (string-append fence pad text pad fence))
      (let [(delimiter (cond [(not (string-contains text "~")) "~"]
                             [(not (string-contains text "=")) "="]
                             [else #false]))]
        (if delimiter
            (string-append delimiter text delimiter)
            text))))

(define (emphasis syntax text)
  "Return TEXT emphasised the way SYNTAX spells it."
  (if (eq? syntax 'markdown)
      (if (string-null? text) text (format #f "*~a*" text))
      (if (string-null? text) text (format #f "/~a/" text))))

(define (strong-text syntax text)
  "Return TEXT strengthened the way SYNTAX spells it."
  (if (eq? syntax 'markdown)
      (if (string-null? text) text (format #f "**~a**" text))
      (if (string-null? text) text (format #f "*~a*" text))))

(define (link syntax url text)
  "Return a link to URL that reads TEXT, the way SYNTAX spells it."
  (if (eq? syntax 'markdown)
      (format #f "[~a](~a)" text url)
      (format #f "[[~a][~a]]" url text)))

(define (code-block syntax language body)
  "Return BODY as a block of code in LANGUAGE, the way SYNTAX spells it."
  (cond
   [(eq? syntax 'markdown)
    (format #f "```~a~%~a~%```~%" (or language "") body)]
   [language
    (format #f "#+begin_src ~a~%~a~%#+end_src~%" language body)]
   [else
    (format #f "#+begin_example~%~a~%#+end_example~%" body)]))

(define (quoted syntax text)
  "Return TEXT as a quotation the way SYNTAX spells it."
  (if (eq? syntax 'markdown)
      (string-join (map (lambda (line) (string-append "> " line))
                        (string-split (string-trim-right text #\newline)
                                      #\newline))
                   "\n")
      (format #f "#+begin_quote~%~a~%#+end_quote"
              (string-trim-right text #\newline))))

(define (bullet syntax depth numbered? index)
  "Return the marker that opens item INDEX of a list at DEPTH."
  (let [(indent (make-string (* 2 depth) #\space))]
    (string-append indent
                   (if numbered?
                       (format #f "~a. " index)
                       (if (eq? syntax 'markdown) "- " "- ")))))


;;; NODES

#| An stexi node is a list whose head names it, sometimes with a @code{%}
node holding its attributes: the node of a reference, the arguments of a
definition, the formatter of a table.  The two accessors below hide that,
so a rule for a node reads as what the node says. |#

(define (attributes node)
  "Return the attribute alist of NODE, or @code{#false}."
  (and (pair? node)
       (pair? (cdr node))
       (pair? (cadr node))
       (eq? (car (cadr node)) '%)
       (cdr (cadr node))))

(define (attribute node key)
  "Return the value of attribute KEY of NODE, or @code{#false}."
  (let [(pair (and=> (attributes node)
                     (lambda (attributes) (assq key attributes))))]
    (and pair (not (null? (cdr pair))) (cadr pair))))

(define (contents node)
  "Return the contents of NODE, without the attributes it carries."
  (if (attributes node)
      (cddr node)
      (cdr node)))

(define (inline syntax nodes)
  "Return NODES read as one line of SYNTAX."
  (string-concatenate
   (map (lambda (node) (inline-node syntax node)) (flatten-top nodes))))

(define (flatten-top nodes)
  "Return NODES, which may be a single node, as a list."
  (cond [(null? nodes) '()]
        [(pair? nodes) nodes]
        [else (list nodes)]))

(define (inline-node syntax node)
  "Return NODE read as text inside a line of SYNTAX."
  (cond
   [(string? node) node]
   [(not (pair? node)) ""]
   [else (inline-markup syntax node)]))

(define (inline-markup syntax node)
  "Return the markup node NODE read as text inside a line of SYNTAX."
  (let [(head (car node))
        (body (contents node))]
      (case head
        [(code var samp file command env option kbd verb)
         (code-span syntax (inline syntax body))]
        [(emph dfn i) (emphasis syntax (inline syntax body))]
        [(strong b) (strong-text syntax (inline syntax body))]
        [(acronym) (or (attribute node 'acronym) (inline syntax body))]
        [(ref xref pxref) (or (attribute node 'name)
                              (attribute node 'node)
                              (inline syntax body))]
        [(uref url)
         (let [(url (or (attribute node 'url) (inline syntax body)))]
           (link syntax url (or (attribute node 'title) url)))]
        [(dots enddots) "…"]
        [(linebreak) "\n"]
        [(result) "⇒"]
        [(expansion) "==>"]
        [(error) "error→"]
        [(print) "-|"]
        [(image) ""]
        ;; Anything else says its own contents: a shape of docstring this
        ;; walk has not met yet still reaches the reader.
        [else (inline syntax body)])))

(define* (blocks syntax nodes #:optional (depth 0))
  "Return NODES read as the blocks of a SYNTAX document at DEPTH.

  A diagram is written by dokgen as a line that names it and the source
  under it; here the two become one fence, so a reader of the Markdown on
  a forge sees the picture the page would have drawn."
  (let loop [(rest (flatten-top nodes)) (out '()) (language #false)]
    (if (null? rest)
        (string-join (reverse out) "")
        (let* [(node (car rest))
               (text (and (pair? node)
                          (eq? (car node) 'para)
                          (inline syntax (contents node))))]
          (cond
           ;; The line that names a diagram is not content: its fence says
           ;; what it is.
           [(and text (string-prefix? "Mermaid diagram" text))
            (loop (cdr rest) out "mermaid")]
           [(and text (string-prefix? "Gnuplot diagram" text))
            (loop (cdr rest) out "gnuplot")]
           [else
            (loop (cdr rest)
                  (cons (block syntax node language depth) out)
                  #false)])))))

(define* (block syntax node language #:optional (depth 0))
  "Return NODE read as one block of SYNTAX, and closed by a blank line.

  DEPTH is how deep the block sits in the list that holds it: a list inside
  an item is indented under it, which is what makes it read as a list of
  its own in both formats."
  (cond
   [(string? node) (format #f "~a~%" node)]
   [(not (pair? node)) ""]
   [else
    (let [(head (car node))
          (body (contents node))]
      (case head
        [(para) (format #f "~a~%~%" (inline syntax body))]
        [(example verbatim lisp smallexample display smallformat)
         (let* [(source (inline syntax body))
                (lines (string-split (string-trim-right source #\newline)
                                     #\newline))
                (marked (and (pair? lines)
                             (string=? (string-trim (last lines))
                                       MERMAID_SOURCE_MARKER)))]
           (if marked
               (code-block syntax "mermaid"
                           (string-join (drop-right lines 1) "\n"))
               (format #f "~a~%" (code-block syntax language source))))]
        [(itemize) (items syntax body #false depth)]
        [(enumerate) (items syntax body #true depth)]
        [(table) (entries syntax node depth)]
        [(quotation)
         (format #f "~a~%~%" (quoted syntax (blocks syntax body depth)))]
        [(heading) (heading syntax 2 (inline syntax body))]
        [(subheading) (heading syntax 3 (inline syntax body))]
        [(subsubheading) (heading syntax 4 (inline syntax body))]
        [(anchor c comment menu contents shortcontents printindex)
         ""]
        [(image) (format #f "~a~%~%" (image syntax node))]
        [(*fragment*) (blocks syntax body depth)]
        [else (format #f "~a~%~%" (inline syntax node))]))]))

(define (items syntax entries numbered? depth)
  "Return ENTRIES, the items of a list at DEPTH, as a list of SYNTAX."
  (let loop [(rest (filter pair? entries)) (index 1) (out '())]
    (if (null? rest)
        (string-join (reverse out) "")
        (let* [(item (car rest))
               (text (string-trim-right
                      (blocks syntax (contents item) (+ 1 depth))
                      #\newline))
               (marker (bullet syntax depth numbered? index))
               (indent (make-string (string-length marker) #\space))
               (lines (string-split text #\newline))
               (body (string-join
                      (cons (string-append marker (car lines))
                            (map (lambda (line) (string-append indent line))
                                 (cdr lines)))
                      "\n"))]
          (loop (cdr rest) (+ 1 index) (cons (format #f "~a~%" body) out))))))

(define (entries syntax node depth)
  "Return the table NODE, which sits at DEPTH, as a list of SYNTAX."
  (let loop [(rest (filter (lambda (child)
                             (and (pair? child) (eq? (car child) 'entry)))
                           (contents node)))
             (out '())]
    (if (null? rest)
        (string-join (reverse out) "")
        (let* [(entry (car rest))
               (term (or (attribute entry 'heading) ""))
               (text (string-trim-right
                      (blocks syntax (contents entry) (+ 1 depth))
                      #\newline))]
          (loop (cdr rest)
                (cons (if (eq? syntax 'markdown)
                          (format #f "- **~a** — ~a~%" term text)
                          (format #f "- ~a :: ~a~%" term text))
                      out))))))

(define (image syntax node)
  "Return the image NODE as SYNTAX reads it."
  (let [(file (or (attribute node 'file) ""))
        (alt (or (attribute node 'alt-text) "diagram"))]
    (if (eq? syntax 'markdown)
        (format #f "![~a](~a)" alt file)
        (format #f "[[file:~a][~a]]" file alt))))


;;; DOCUMENTS

#| A document of one module is what a reader who arrives at a forge, a wiki
|#

(define (document-name module-name format-name)
  "Return the file a module's document is written to.

  @strong{module-name} (list of symbols):
    The module the document is about.

  @strong{format-name} (string):
    @samp{markdown} or @samp{org}.

  @strong{Return value} (string):
    The module's own name beside the extension the format is read with,
    so the file a link points at and the file the command writes cannot
    disagree."
  (format #f "~a.~a" (stexi:module-id module-name)
          (or (assoc-ref DOCUMENT_EXTENSIONS format-name) format-name)))

(define (definition-node name value module-name)
  "Return the stexi of the definition of NAME, without the code behind it."
  (car (contents (stexi:api-binding name value module-name #:source? #false))))

(define (definition-document syntax name value module-name)
  "Return the definition of NAME as the blocks SYNTAX reads."
  (let* [(node (definition-node name value module-name))
         (arguments (and node (attribute node 'arguments)))]
    (string-append
     (heading syntax 3 (symbol->string name))
     (if (and arguments (string? arguments) (not (string-null? arguments)))
         (format #f "~a~%~%" (code-span syntax arguments))
         "")
     (blocks syntax (contents node)))))

(define (kind-title kind)
  "Return KIND, the name of a group of objects, as a heading reads."
  (string-append (string-upcase (substring kind 0 1)) (substring kind 1)))

(define (kind-document syntax module-name group)
  "Return one kind of a module's API as the blocks SYNTAX reads."
  (string-append
   (heading syntax 2 (kind-title (car group)))
   (string-concatenate
    (map (lambda (object)
           (definition-document syntax (car object) (cdr object) module-name))
         (cdr group)))))

(define (module-document module-name syntax)
  "Return the documentation of MODULE-NAME as a whole document of SYNTAX."
  (let* [(interface (resolve-interface module-name))
         (groups (group-api-objects interface))
         (title (format #f "~a" module-name))
         (description (string-trim-right
                       (blocks syntax
                               (contents (stexi:module-description module-name)))
                       #\newline))]
    (string-append
     (if (eq? syntax 'markdown)
         (format #f "# ~a~%~%" title)
         (format #f "#+title: ~a~%~%" title))
     (if (string-null? description) "" (format #f "~a~%~%" description))
     (string-concatenate
      (map (lambda (group) (kind-document syntax module-name group)) groups)))))

(define (module-markdown module-name)
  "Return the documentation of MODULE-NAME as a Markdown document."
  (module-document module-name 'markdown))

(define (module-org module-name)
  "Return the documentation of MODULE-NAME as an Org document."
  (module-document module-name 'org))

(define (document-link syntax file text)
  "Return a link to the document at FILE that reads TEXT.

  Markdown and Org agree on the square brackets and disagree on everything
  else: a file the reader's own machine holds is a @samp{file:} link to an
  Org reader, and a plain path to a Markdown one."
  (if (eq? syntax 'markdown)
      (link syntax file text)
      (format #f "[[file:~a][~a]]" file text)))

(define (index-document module-names syntax)
  "Return an index of MODULE-NAMES as a document of SYNTAX.

  The index is the page a reader arrives at: the library's name, and every
  module as a link to the file its document was written to, with the
  number of names under it."
  (let [(title (stexi:library-title module-names))]
    (string-append
     (if (eq? syntax 'markdown)
         (format #f "# ~a~%~%" title)
         (format #f "#+title: ~a~%~%" title))
     (format #f "Every module the reference documents, in the order it documents them: each file holds the names the module exports and the docstrings they were written with.~%~%")
     (string-concatenate
      (map (lambda (module-name)
             (let [(name (format #f "~a" module-name))
                   (file (document-name module-name
                                        (if (eq? syntax 'markdown)
                                            "markdown" "org")))
                   (count (length (api-symbols (resolve-interface module-name))))]
               (format #f "- ~a: ~a ~a~%"
                       (document-link syntax file name)
                       count
                       (if (= 1 count) "name" "names"))))
           module-names)))))

(define (index-markdown module-names)
  "Return an index of MODULE-NAMES as a Markdown document."
  (index-document module-names 'markdown))

(define (index-org module-names)
  "Return an index of MODULE-NAMES as an Org document."
  (index-document module-names 'org))
