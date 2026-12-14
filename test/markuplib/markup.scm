;; guile-dokgen --- test: markuplib/markup
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:
;;
;; A module whose documentation carries the markup a reader of a page meets:
;; inline code, a variable, emphasis, an example with its result, a list, a
;; link and a diagram.  An export to a format that is not Texinfo has to say
;; each of them the way that format spells it, so this module is what the
;; prose renderer is read through.

;;; Code:

(define-module (markuplib markup)
  #:export (backticked greet describe nested tabulated))


(define (greet name)
  "Return a greeting for @var{name}, as @code{greet} does.

@example
(greet \"world\") @result{} \"Hello, world!\"
@end example

A reader may also:
@itemize
@item ask for @emph{nothing}, which returns the greeting alone;
@item read @uref{https://example.org/greeting, the greeting guide}.
@end itemize"
  (string-append "Hello, " name "!"))


(define (describe thing)
  "Draw the way @var{thing} reaches the manual.

```mermaid
graph LR
  thing --> manual
```"
  thing)


(define (backticked)
  "The name @code{odd`name} carries a backtick, and @code{a`b`c} carries two."
  #true)


(define (tabulated thing)
  "What @var{thing} is made of:
@table @code
@item first
The part a reader reads first.
@item second
The part that follows it.
@end table"
  thing)


(define (nested)
  "A list of two, the first of which holds another:
@itemize
@item the outer first,
@itemize
@item which holds this one;
@end itemize
@item the outer last.
@end itemize"
  #true)
