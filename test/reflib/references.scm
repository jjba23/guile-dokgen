;; guile-dokgen --- test: reflib/references
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:
;;
;; A library whose docstrings point at nodes, so that the pass which checks
;; a reference has one of each kind to look at: a node this run generates, a
;; node only the manual the chapter is included in documents, a node nothing
;; documents at all, and a node of a manual dokgen was not given.

;;; Code:

(define-module (reflib references)
  #:export (documents-itself
            points-inward
            points-nowhere
            points-elsewhere))


(define (documents-itself)
  "Is described in @ref{reflib_references}, which this run writes."
  1)


(define (points-inward)
  "Is described in @ref{Hand Written}, which only the manual documents."
  2)


(define (points-nowhere)
  "Is described in @ref{No Where}, which nothing documents."
  3)


(define (points-elsewhere)
  "Is described in @ref{Top,,,(guile)}, which is a node of another manual."
  4)
