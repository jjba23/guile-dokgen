;; guile-dokgen --- test: veritas/unit/prose-spec
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

#| What (dokgen templates prose) makes of a module's documentation: the same
extraction the chapter is written from, said in Markdown and in Org.

A docstring is Texinfo, and the two formats spell the same things
differently: a heading, an inline code span, emphasis, a link, a list, a
quotation and a fence.  What these cases hold to is that every one of them
reaches the reader, that a name which carries a backtick is still one code
span, and that the source panel the chapter keeps for a web page is not
dragged into a file a reader will read as prose. |#

(define-module (veritas unit prose-spec)
  #:use-module (dokgen templates prose)
  #:use-module (veritas all))


;;; CONSTANTS

;; A module of the test tree whose docstrings carry one of each shape.
(define MODULE '(markuplib markup))


;;; SUITES

(define markdown-suite
  (suite "A module's documentation as Markdown"
         (test "the module is the title, and its names are grouped by kind"
               (let ((document (module-markdown MODULE)))
                 (assert-contains #:expect document
                                  #:got "# (markuplib markup)"
                                  #:name "the module names the document")
                 (assert-contains #:expect document
                                  #:got "## Procedures"
                                  #:name "a kind of name is a heading")
                 (assert-contains #:expect document
                                  #:got "### greet"
                                  #:name "and every name is under it")))
         (test "inline Texinfo becomes inline Markdown"
               (assert-contains
                #:expect (module-markdown MODULE)
                #:got "Return a greeting for `name`, as `greet` does."
                #:name "code and variables are code spans"))
         (test "an example becomes a fenced block, and its result an arrow"
               (assert-contains
                #:expect (module-markdown MODULE)
                #:got "```\n(greet \"world\") ⇒ \"Hello, world!\"\n```"
                #:name "the example is read as code"))
         (test "a list stays a list, and its emphasis is Markdown's"
               (assert-contains
                #:expect (module-markdown MODULE)
                #:got "- ask for *nothing*, which returns the greeting alone;"
                #:name "the item is a bullet with emphasis"))
         (test "a link becomes a link"
               (assert-contains
                #:expect (module-markdown MODULE)
                #:got "[the greeting guide](https://example.org/greeting)"
                #:name "the description is what a reader reads"))
         (test "a diagram becomes a fence of its own language"
               (assert-contains
                #:expect (module-markdown MODULE)
                #:got "```mermaid\ngraph LR\n  thing --> manual\n```"
                #:name "a forge draws a mermaid fence"))
         (test "a name with a backtick in it is still one code span"
               (assert-contains
                #:expect (module-markdown MODULE)
                #:got "``odd`name``"
                #:name "the fence is longer than the run inside it"))
         (test "a table becomes a list a reader can scan"
               (assert-contains
                #:expect (module-markdown MODULE)
                #:got "- **first** — The part a reader reads first."
                #:name "the term and what it means are one row"))
         (test "a list inside a list keeps its depth"
               (assert-contains
                #:expect (module-markdown MODULE)
                #:got "  - which holds this one;"
                #:name "the inner item is indented under the outer one"))
         (test "the source a web page keeps out of the prose is left out"
               (let ((document (module-markdown MODULE)))
                 (assert-not-contains #:expect document
                                      #:got "dk_source"
                                      #:name "no anchor")
                 (assert-not-contains #:expect document
                                      #:got "(define (backticked)"
                                      #:name "and no source panel")))
         (test "the index links the modules it holds"
               (let ((index (index-markdown (list MODULE))))
                 (assert-contains #:expect index
                                  #:got "# Markuplib API"
                                  #:name "the library names the index")
                 (assert-contains #:expect index
                                  #:got "[(markuplib markup)](markuplib_markup.md)"
                                  #:name "and every module is a link to its file")))))

(define org-suite
  (suite "A module's documentation as Org"
         (test "the module is the title, and its names are grouped by kind"
               (let ((document (module-org MODULE)))
                 (assert-contains #:expect document
                                  #:got "#+title: (markuplib markup)"
                                  #:name "the module names the document")
                 (assert-contains #:expect document
                                  #:got "* Procedures"
                                  #:name "a kind of name is a heading")
                 (assert-contains #:expect document
                                  #:got "** greet"
                                  #:name "and every name is under it")))
         (test "inline Texinfo becomes inline Org"
               (assert-contains
                #:expect (module-org MODULE)
                #:got "Return a greeting for ~name~, as ~greet~ does."
                #:name "code and variables are verbatim"))
         (test "an example becomes a block, and its result an arrow"
               (assert-contains
                #:expect (module-org MODULE)
                #:got (format #f "#+begin_example~%(greet \"world\") ⇒ \"Hello, world!\"~%#+end_example")
                #:name "the example is read as code"))
         (test "a list stays a list, and its emphasis is Org's"
               (assert-contains
                #:expect (module-org MODULE)
                #:got "- ask for /nothing/, which returns the greeting alone;"
                #:name "the item is a bullet with emphasis"))
         (test "a link becomes an Org link"
               (assert-contains
                #:expect (module-org MODULE)
                #:got "[[https://example.org/greeting][the greeting guide]]"
                #:name "the description is what a reader reads"))
         (test "a diagram becomes a block of its own language"
               (assert-contains
                #:expect (module-org MODULE)
                #:got (format #f "#+begin_src mermaid~%graph LR~%  thing --> manual~%#+end_src")
                #:name "the source a reader can draw stays a diagram"))
         (test "the index links the modules it holds"
               (let ((index (index-org (list MODULE))))
                 (assert-contains #:expect index
                                  #:got "#+title: Markuplib API"
                                  #:name "the library names the index")
                 (assert-contains #:expect index
                                  #:got "[[file:markuplib_markup.org][(markuplib markup)]]"
                                  #:name "and every module is a link to its file")))))

(define (spec)
  (veritas-run markdown-suite org-suite))
