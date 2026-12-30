;;; cli.el --- Doom CLI settings -*- lexical-binding: t; -*-

;; `doom env' snapshots the calling shell. Run from inside a Kiro session, it
;; would persist that session's runtime paths and ready-file, and every Kiro
;; later started in the daemon hangs at "Initializing" once they are gone.
(with-eval-after-load 'doom-cli
  (add-to-list 'doom-env-deny "^KIRO_")
  (add-to-list 'doom-env-deny "^CLOUD_CONFIG_ENDPOINT$"))
