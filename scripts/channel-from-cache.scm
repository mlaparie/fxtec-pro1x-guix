;;; scripts/channel-from-cache.scm — point one channel of a channels file at a
;;; local copy, pinned to COMMIT (scripts/deploy.sh, when git.sr.ht is down).
;;;
;;;   guile scripts/channel-from-cache.scm FILE URL LOCAL-URL COMMIT
;;;
;;; Rewrites FILE in place; its comments are lost.

(use-modules (ice-9 pretty-print) (ice-9 match) (srfi srfi-1))
(match (command-line)
  ((_ file url local commit)
   (define (fix form)
     (match form
       (('channel fields ...)
        (if (member `(url ,url) fields)
            `(channel ,@(filter-map (match-lambda
                                      (('url _) `(url ,local))
                                      (('commit _) #f)
                                      (f f))
                                    fields)
                      (commit ,commit))
            form))
       (x x)))
   (let ((expr (call-with-input-file file read)))
     (call-with-output-file file
       (lambda (port) (pretty-print (map fix expr) port))))))
