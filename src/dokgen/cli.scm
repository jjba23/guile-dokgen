;; guile-dokgen --- the command-line interface
;;
;; SPDX-License-Identifier: MIT
;; Copyright ?? Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:

#| This module defines the command-line interface of the
@command{dokgen} program. See the @ref{CLI} section for additional
information.

The variable @code{spec} is the specification of the interface, a
@code{<configuration>} record as defined by the guile-config library.
It names the program, states its version, license and author, and
declares the four subcommands: @code{api} with its @code{sources}
argument and its @code{destination} keyword, @code{html} with the
keywords that render the chapter as pages, @code{check}, and
@code{stats}. The procedure @code{call} dispatches a command line to the
procedure that carries it out. |#

;;; Code:

(define-module (dokgen cli)
  #:use-module (config)
  #:use-module (config api)
  #:use-module (config licenses)
  #:use-module (dokgen commands)
  #:use-module (dokgen diagrams)
  #:use-module (ice-9 format)
  #:use-module (ice-9 match)
  #:use-module (srfi srfi-1)
  #:export (call
            spec))


;;; ARGUMENTS AND FLAGS

(define sources
  (argument (name 'sources)
            (synopsis "Absolute or relative paths to Guile Scheme modules that compose the code whose API documentation will be extracted.")
            (example "libz or \"libz.scm libz\"")
            (handler (lambda (sources)
                       ;; Convert string of space-separated sources to
                       ;; to list of sources.
                       (string-split sources #\space)))
            (test (lambda (sources) (every file-exists? sources)))))

(define destination
  (switch (name 'destination)
          (synopsis "Absolute or relative path to a directory where the final documentation will be saved.")
          (example "/home/user/project/doc/api")
          (default DEFAULT_DOC_PATH)))

(define mermaid-command
  (switch (name 'mermaid-command)
          (synopsis "Command that draws a mermaid diagram, with %i standing for the diagram's source and %o for the path its image is written to. An empty command draws nothing; without an image the page draws the diagram itself.")
          (example "mmdc --input %i --output %o.png --backgroundColor transparent")
          (default DEFAULT_MERMAID_COMMAND)))

(define repository
  (switch (name 'repository)
          (synopsis "Base URL the recorded source paths hang from, such as https://github.com/owner/repo/blob/trunk, so that a page can link a definition to the file it is written in. Omitted, the path and line are shown without a link.")
          (example "https://github.com/jjba23/guile-dokgen/blob/trunk")
          ;; The command line has no absent string, so the empty one is how
          ;; a run says it has no repository to link to.
          (default "")))

(define gnuplot-command
  (switch (name 'gnuplot-command)
          (synopsis "Command that draws a gnuplot diagram, with %i standing for the script dokgen writes and %o for the path its image is written to. An empty command draws nothing.")
          (example "gnuplot %i")
          (default DEFAULT_GNUPLOT_COMMAND)))

(define title
  (switch (name 'title)
          (synopsis "What the rendered manual is called. An empty title takes the name the chapter gives the library, such as Sift API.")
          (example "Sift API")
          (default "")))

(define css
  (switch (name 'css)
          (synopsis "URL of a stylesheet the site already carries, named in every page before the chapter's own, so that a project's pages keep the colours of the site they belong to.")
          (example "https://example.org/site.css")
          (default "")))

(define one-page
  (switch (name 'one-page)
          (synopsis "Render the whole manual as one page instead of one page per node, which is what a reader who searches or prints the lot wants.")
          (example "--one-page")
          (default #false)
          (test boolean?)))

(define split
  (switch (name 'split)
          ;; `-s' is the sources, so the switch takes a letter of its own.
          (character #\p)
          (synopsis "Write the chapter as an index that includes one file per module, so that a change to one docstring is a change to one file a reviewer can read.")
          (example "--split")
          (default #false)
          (test boolean?)))

(define manual
  (switch (name 'manual)
          (synopsis "Texinfo file the chapter is included in, whose nodes and anchors a docstring may refer to, so that a reference the manual keeps is told apart from one nothing documents. Omitted, a reference to that manual is reported too.")
          (example "manual/main.texi")
          (default "")))

(define document-format
  (switch (name 'format)
          (synopsis "What to write: markdown, org, latex or pdf. The first two are one document per module beside an index that links them; latex and pdf are the chapter rendered by Texinfo.")
          (example "markdown")
          (default "markdown")))



;;; CLI SPECIFICATION

(define spec
  (configuration
   (name 'dokgen)
   (synopsis "Generate API documentation.")
   (description
    "This is the command-line interface of Guile Dokgen, a software to generate API documentation for GNU Guile Scheme projects.")
   (version "0.29.0")
   (license expat)
   (author "Josep Bigorra")

   (subcommands
    (list
     (configuration
      (name 'api)
      (synopsis "Extract the API documentation of the given Guile Scheme package or module.")
      (arguments (list sources))
      (keywords (list destination mermaid-command gnuplot-command repository
                      split)))

     (configuration
      (name 'html)
      (synopsis "Render the API documentation of the given Guile Scheme package or module as pages a browser reads, one page per node or one page in all.")
      (arguments (list sources))
      (keywords (list destination mermaid-command gnuplot-command repository
                      title css one-page)))

     (configuration
      (name 'export)
      (synopsis "Write the API documentation of the given Guile Scheme package or module as Markdown, Org, LaTeX or PDF.")
      (arguments (list sources))
      (keywords (list document-format destination title repository
                      mermaid-command gnuplot-command)))

     (configuration
      (name 'check)
      (synopsis "Report the exported procedures and macros that have no documentation string, and the references a docstring makes to a node nothing documents.")
      (arguments (list sources))
      (keywords (list manual)))

     (configuration
      (name 'stats)
      (synopsis "Measure the sources: lines, decision points, authors and churn.")
      (arguments (list sources))
      (keywords (list destination)))))))



;;; COMMAND OBSERVER

(define (call command spec)
  "Call an appropriate procedure for the given command.

  @strong{command} (list):
    A list of strings that represent a command-line instruction passed
    to the program (see Guile's command-line procedure).

  @strong{spec} (Configuration):
    A @code{<configuration>} record as defined by the guile-config
    library, which specifies the command-line interface of the program.

  @strong{Result}:
    The @var{command} is followed. If the command is not recognized,
    display help information."
  (let* [(options (getopt-config-auto command spec))
         (sources (option-ref options '(sources)))
         (destination (or (option-ref options 'destination) DEFAULT_DOC_PATH))
         (mermaid-command (or (option-ref options 'mermaid-command)
                              DEFAULT_MERMAID_COMMAND))
         (gnuplot-command (or (option-ref options 'gnuplot-command)
                              DEFAULT_GNUPLOT_COMMAND))
         (repository
          (let [(value (option-ref options 'repository))]
            (and (string? value)
                 (> (string-length value) 0)
                 value)))
         ;; The command line has no absent string either: the empty one is
         ;; how a run says it was given no manual to read.
         (manual-file
          (let [(value (option-ref options 'manual))]
            (and (string? value)
                 (> (string-length value) 0)
                 value)))]

    (catch 'match-error
      (lambda ()
        (match (full-command options)
          ((_ "api") (api sources destination mermaid-command gnuplot-command
                          #:repository repository
                          #:split (option-ref options 'split)))
          ;; A site that was asked for and not written is not a success, so
          ;; the command says so with its exit status.
          ((_ "html") (unless (html sources
                                    #:destination destination
                                    #:title (or (option-ref options 'title) "")
                                    #:css (or (option-ref options 'css) "")
                                    #:one-page (option-ref options 'one-page)
                                    #:mermaid-command mermaid-command
                                    #:gnuplot-command gnuplot-command
                                    #:repository repository)
                        (exit 1)))
          ;; A document that was asked for and not written is not a success.
          ((_ "export") (unless (export-documentation
                                 sources
                                 #:format-name (or (option-ref options 'format)
                                                   "markdown")
                                 #:destination destination
                                 #:title (or (option-ref options 'title) "")
                                 #:repository repository
                                 #:mermaid-command mermaid-command
                                 #:gnuplot-command gnuplot-command)
                          (exit 1)))
          ((_ "stats") (stats sources destination))
          ;; A name with no documentation, and a reference to a node nothing
          ;; documents, are what `check' exists to find, so they are what its
          ;; exit status has to say.
          ((_ "check") (unless (zero? (check sources #:manual manual-file))
                         (exit 1)))))

      (lambda (. args)
        (begin (format #true "ERROR: Command not found: ~a~%~%" command)
               (emit-help options))))))
