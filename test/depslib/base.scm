;; guile-dokgen --- test: depslib/base
;;
;; SPDX-License-Identifier: MIT
;; Copyright © Josep Bigorra <jjbigorra@gmail.com>

;;; Commentary:
;;
;; A module the other half of this fixture library imports, so that a
;; dependency graph has an edge inside the library and none outside it.

;;; Code:

(define-module (depslib base)
  #:export (base-value))


(define base-value 42)
