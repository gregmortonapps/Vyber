"""Bug report text and preview, shared by Vapor and Vyber (keep both copies identical).

Reports become public GitHub issues, so three rules hold here:
  1. Logs are only added when the person ticks the box.
  2. Names that identify the person or the PC are removed from logs.
  3. The person sees the exact text, and can edit it, before anything is sent.
"""

import json
import os
import re

MAX_LOG_LINES = 250
TITLE_PREFIX = "[Bug Report] "
MAX_TITLE = 187  # the report service cuts the whole title at 200 characters
MAX_BODY_BYTES = 60000  # the report service accepts 64 KB in all

_USER_PATH = re.compile(
    r"""([\\/]{1,4}users[\\/]{1,4}|\busers\\{1,4})"""
    r"""(?:[^\\/:*?"<>|`\r\n]{1,64}(?=[\\/])|[^\\/:*?"'<>|()\[\],;`\r\n]{1,20})""",
    re.IGNORECASE)
_EMAIL = re.compile(r"[\w.+-]{1,64}@[\w-]{1,63}(?:\.[\w-]{1,63})+")


def redact_paths(text):
    """Remove the account name from Windows user folders (C:\\Users\\<name>\\...)."""
    return _USER_PATH.sub(lambda m: m.group(1) + "[REDACTED]", text)


def redact_logs(text, names=None):
    """Remove user folders, email addresses, and the account and PC names.

    A name inside a longer word (Al in Alert) stays; one next to _ or a digit goes."""
    text = _EMAIL.sub("[REDACTED]", redact_paths(text))
    if names is None:
        names = [os.environ.get("USERNAME"), os.path.basename(os.path.expanduser("~")),
                 os.environ.get("COMPUTERNAME")]
    for name in sorted({n.strip() for n in names if n and len(n.strip()) >= 2},
                       key=len, reverse=True):
        text = re.sub(r"(?<![^\W\d_])" + re.escape(name) + r"(?![^\W\d_])", "[REDACTED]", text,
                      flags=re.IGNORECASE)
    return text


def read_recent_logs(log_path, names=None):
    """Return the last lines of the log, cleaned, or None when there is nothing to add."""
    if not os.path.exists(log_path):
        return None
    with open(log_path, "r", encoding="utf-8", errors="replace") as f:
        text = "".join(f.readlines()[-MAX_LOG_LINES:]).strip()
    return redact_logs(text, names).replace("```", "'''") or None


def drop_old_log(log_path):
    """Delete a log written by version 1.0.0, once. It can hold window titles or sound names,
    which later versions never write. Call before the first line of a run is logged."""
    marker = str(log_path) + ".v2"
    try:
        if not os.path.exists(marker):
            if os.path.exists(log_path):
                os.remove(log_path)
            with open(marker, "w", encoding="utf-8") as f:
                f.write("Log written by version 1.0.1 or later.\n")
    except OSError:
        pass


def body_bytes(body):
    return len(json.dumps(body).encode("utf-8"))


def build_body(app_name, description, system_info=None, logs=None):
    """Put the report together. The oldest log lines are dropped if it would be too long."""
    log_lines = logs.split("\n") if logs else []
    while True:
        parts = ["## Description", redact_paths(description)]
        if system_info:
            parts += ["\n## System Information", system_info]
        if log_lines:
            parts += ["\n## Recent Logs", "<details>",
                      f"<summary>Click to expand logs (last {len(log_lines)} lines)</summary>",
                      "", "```", *log_lines, "```", "</details>"]
        parts += ["\n---", f"*Submitted via {app_name}*"]
        body = "\n".join(parts)
        if body_bytes(body) <= MAX_BODY_BYTES or not log_lines:
            return body
        log_lines = log_lines[max(1, len(log_lines) // 10):]


def show_preview(parent, app_name, title, body, icon_path=None, on_shown=None):
    """Show the exact report before it is posted.

    Returns (title, text) to post, with the person's edits, or None if they cancelled.
    """
    import tkinter as tk
    import customtkinter as ctk

    result = [None]
    had_grab = parent.grab_current()

    dialog = tk.Toplevel(parent)
    dialog.withdraw()
    dialog.configure(bg="#2b2b2b")
    dialog.title(f"{app_name} - Check your report")
    if icon_path and os.path.exists(icon_path):
        try:
            dialog.iconbitmap(icon_path)
        except Exception:
            pass

    outer = ctk.CTkFrame(dialog, fg_color="#2b2b2b", corner_radius=0)
    outer.pack(fill="both", expand=True)

    ctk.CTkLabel(outer, text="Check your report before you post it",
                 font=("Calibri", 21, "bold")).pack(pady=(18, 4))
    wrapped = [
        ctk.CTkLabel(outer, font=("Calibri", 14), text_color="orange",
                     text="This will be public on GitHub, where anyone can read it."),
        ctk.CTkLabel(outer, font=("Calibri", 13), text_color="gray70",
                     text="Below is everything that gets posted. "
                          "Change or delete anything you don't want to share."),
    ]
    wrapped[0].pack()
    wrapped[1].pack(pady=(2, 10))
    title_row = ctk.CTkFrame(outer, fg_color="transparent")
    title_row.pack(fill="x", padx=20, pady=(0, 8))
    ctk.CTkLabel(title_row, text=TITLE_PREFIX, font=("Calibri", 14, "bold")).pack(side="left")
    title_entry = ctk.CTkEntry(title_row, font=("Calibri", 14), height=32)
    title_entry.pack(side="left", fill="x", expand=True)
    title_entry.insert(0, " ".join(title.split())[:MAX_TITLE])

    # Buttons first, so a small screen shrinks the text box and never hides them
    status = ctk.CTkLabel(outer, text="", font=("Calibri", 13), text_color="#ff6b6b")
    buttons = ctk.CTkFrame(outer, fg_color="transparent")
    buttons.pack(side="bottom", pady=(4, 18))
    status.pack(side="bottom")

    box = ctk.CTkTextbox(outer, wrap="word", font=("Consolas", 12))
    box.pack(fill="both", expand=True, padx=20)
    box.insert("1.0", body)

    def post():
        text = box.get("1.0", "end-1c").strip()
        final_title = title_entry.get().strip()
        if not final_title:
            status.configure(text="Please enter a title.")
        elif len(final_title) > MAX_TITLE:
            status.configure(text=f"Please shorten the title to {MAX_TITLE} characters.")
        elif not text:
            status.configure(text="The report is empty.")
        elif body_bytes(text) > MAX_BODY_BYTES:
            status.configure(text="This report is too long. Please delete some of it.")
        else:
            result[0] = (final_title, text)
            dialog.destroy()

    ctk.CTkButton(buttons, text="Cancel", width=150, height=36, corner_radius=10,
                  fg_color="#6c757d", hover_color="#5a6268", font=("Calibri", 16),
                  command=dialog.destroy).pack(side="left", padx=12)
    ctk.CTkButton(buttons, text="Post Publicly", width=150, height=36, corner_radius=10,
                  fg_color="#2563eb", hover_color="#1d4ed8", font=("Calibri", 16),
                  command=post).pack(side="left", padx=12)

    # customtkinter scales its text with the Windows display setting, but not a plain window
    scale = ctk.ScalingTracker.get_widget_scaling(outer)
    width = min(round(640 * scale), dialog.winfo_screenwidth() - 40)
    height = min(round(640 * scale), dialog.winfo_screenheight() - 120)
    for label in wrapped:
        label.configure(wraplength=max(200, round(width / scale) - 60))
    x = (dialog.winfo_screenwidth() - width) // 2
    y = max(0, (dialog.winfo_screenheight() - height) // 2 - 20)
    dialog.geometry(f"{width}x{height}+{x}+{y}")
    dialog.minsize(min(width, round(520 * scale)), min(height, round(380 * scale)))
    dialog.transient(parent)
    dialog.bind("<Escape>", lambda _e: dialog.destroy())
    dialog.update()
    dialog.deiconify()
    if on_shown:
        on_shown(dialog)
    dialog.lift()
    dialog.focus_force()
    dialog.grab_set()
    dialog.wait_window()
    if had_grab is not None:
        try:
            had_grab.grab_set()
        except Exception:
            pass
    return result[0]
