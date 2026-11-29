;; guile-dokgen --- test: depslib/uses
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:
;;
;; A module that draws on one module of its own library and on one that is
;; not part of the library at all: only the first is a dependency a
;; chapter can draw, because the second has no section to point at.

;;; Code:

(define-module (depslib uses)
  #:use-module (depslib base)
  #:use-module (ice-9 format)
  #:export (twice-the-value))


(define (twice-the-value)
  "Return the fixture's value doubled, as a string."
  (format #false "~a" (* 2 base-value)))
