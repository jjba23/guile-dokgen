;; guile-dokgen --- test: proselib/prose
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:
;;
;; A module whose docstrings mention names, so that the pass which turns a
;; mention into a reference has something to point at and something to
;; report: one name it exports and one it keeps to itself.

;;; Code:

(define-module (proselib prose)
  #:export (pointed-at helper))


(define (pointed-at)
  "Calls @code{helper}, which is exported, and @code{private-helper},
which this module does not export."
  (helper))


(define (helper)
  "Returns one, which @code{pointed-at} calls."
  1)


(define (private-helper)
  2)
