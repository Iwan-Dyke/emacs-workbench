# shellcheck shell=bash
# Sourced by test/run-behaviour-tests.sh in the disposable test environment.

test_jira_config() {
    info "── Jira Configuration ──"

    if [[ "$PROFILE" != "work" ]]; then
        info "(skipped — work profile only)"
        return
    fi

    assert_not_nil "jira project is configured" \
        'workbench-jira-project'

    assert_not_nil "jira user is configured" \
        'workbench-jira-user'

    # CC fetch has been triggered (data will arrive async)
    assert_not_nil "command centre fetch was triggered" \
        '(or (gethash (quote cc) workbench-async--processes) workbench-cc--data)'
}

test_treemacs_config() {
    info "── Treemacs Configuration ──"

    assert_equal "treemacs-missing-project-action is remove" \
        'treemacs-missing-project-action' \
        "remove"

    assert_equal "treemacs-width-is-initially-locked is nil" \
        '(bound-and-true-p treemacs-width-is-initially-locked)' \
        "nil"

    assert_equal "treemacs-position is left" \
        '(if (boundp (quote treemacs-position)) (symbol-name treemacs-position) "left")' \
        '"left"'
}

test_persp_config() {
    info "── Persp/Workspace Config ──"

    # Auto-save should be disabled (ADR 0013)
    assert_equal "persp-auto-save-opt is 0" \
        'persp-auto-save-opt' \
        "0"

    # Delete-frame should not kill workspaces
    assert_equal "workspace delete hook removed from delete-frame" \
        '(member #'"'"'+workspaces-delete-associated-workspace-h delete-frame-functions)' \
        "nil"
}

test_lsp_config() {
    info "── LSP Configuration ──"

    # LSP vars are deferred until lsp-mode loads; just check they're configured
    assert_not_nil "lsp-auto-guess-root configured" \
        '(or (bound-and-true-p lsp-auto-guess-root)
             (not (boundp (quote lsp-auto-guess-root))))'

    assert_equal "lsp breadcrumbs disabled" \
        '(bound-and-true-p lsp-headerline-breadcrumb-enable)' \
        "nil"
}

test_formatting() {
    info "── Formatting ──"

    assert_true "Ruff is registered for Python buffers" \
        '(progn
           (require (quote apheleia))
           (and (eq (alist-get (quote python-mode) apheleia-mode-alist) (quote ruff))
                (equal (alist-get (quote ruff) apheleia-formatters) (list "ruff" "format" "-"))))'
}

test_mermaid() {
    assert_true "Org passes a named Mermaid block to mmdc as PNG and respects :file" \
        '(progn
           (require (quote org))
           (require (quote ob-mermaid))
           (let (commands)
             (cl-letf (((symbol-function (quote org-babel-eval))
                        (lambda (command _body) (push command commands))))
               (dolist (args (list "" " :file explicit.svg"))
                 (with-temp-buffer
                   (org-mode)
                   (insert "#+name: flow\n#+begin_src mermaid" args "\ngraph TD\nA-->B\n#+end_src\n")
                   (goto-char (point-min))
                   (forward-line)
                   (let ((info (org-babel-get-src-block-info)))
                     (org-babel-execute:mermaid (nth 1 info) (nth 2 info))))))
             (and (= (length commands) 2)
                  (string-search "explicit.svg" (car commands))
                  (string-search "flow.png" (cadr commands)) t)))'
}

test_markdown_preview() {
    info "── Markdown Preview ──"
    assert_true "Markdown keeps the Doom renderer fallback" \
        '(progn
           (require (quote markdown-mode))
           (and (eq markdown-command (quote +markdown-compile))
                (eq (car +markdown-compile-functions) (quote workbench--markdown-compile))))'

    if command -v pandoc >/dev/null 2>&1; then
        assert_true "Pandoc renders a themed preview without a Mermaid filter" \
            '(let ((out (generate-new-buffer " *workbench preview*")))
               (unwind-protect
                   (with-temp-buffer
                     (markdown-mode)
                     (insert "# Local preview\n\nA plain paragraph.")
                     (markdown-standalone (buffer-name out))
                     (with-current-buffer out
                       (goto-char (point-min))
                       (and (search-forward "--accent-soft" nil t)
                            (search-forward "Local preview</h1>" nil t)
                            (search-forward "<p>A plain paragraph.</p>" nil t) t)))
                 (kill-buffer out)))'
    else
        info "Pandoc unavailable, skipping HTML rendering"
    fi
}

test_web_themes() {
    # The daemon may already have loaded Gnus, hiding a first-use EWW failure.
    local version theme
    version=$(emacs -Q --batch --eval '(princ emacs-version)') || die "Cannot identify test Emacs"
    for theme in workbench-wayne-tech workbench-imperial workbench-tardis workbench-matrix workbench-matrix-terminal; do
        if emacs -Q --batch -L "$EMACSDIR/.local/straight/build-$version/doom-themes" \
                -l "$DOOMDIR/themes/$theme-theme.el" --eval "(enable-theme '$theme)" \
                --eval "(require 'eww)"; then
            pass "EWW loads after $theme in a fresh Emacs"
        else
            fail "EWW failed to load after $theme"
        fi
    done
}

test_local_links() {
    info "── Project links and offline web search ──"
    test_web_themes
    assert_true "Web opens a result, returns to the editor, resumes offline and visits an address" \
        '(with-selected-frame (seq-find (lambda (frame)
                                         (and (display-graphic-p frame) (frame-visible-p frame)
                                              (not (frame-parent frame))))
                                       (frame-list))
           (set-buffer (window-buffer))
           (load (expand-file-name "~/bin/web.el") nil t)
           (wb-web-journey))'
    if [[ "$PROFILE" == personal ]]; then
        assert_true "SPC P m saves a step, Resume shows updates, RET restores the line and D forgets only the step" \
            '(with-selected-frame (seq-find (lambda (frame)
                                             (and (display-graphic-p frame) (frame-visible-p frame)
                                                  (not (frame-parent frame))))
                                           (frame-list))
               (set-buffer (window-buffer))
               (load (expand-file-name "~/bin/links-steps.el") nil t)
               (wb-links-personal-journey))'
    fi
}
