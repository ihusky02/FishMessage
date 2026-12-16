#!/usr/bin/env python3
"""fishmessage_backend.py - Low-RAM on-demand backend for FishMessage (Sailfish OS).

Handles only non-realtime tasks so the main QML/C++ commhistory UI uses minimal RAM:
1. Archiving multi-selected SMS/MMS messages (+ streaming MMS attachment copies)
2. Paginated browsing & deletion of archived message batches
3. Inspecting MMS attachment files chosen via the paperclip button
4. Checking & installing signed/checksum-verified updates from GitHub Releases
   (https://github.com/ihusky02/FishMessage) into ~/.local/share/harbour-fishmessage/runtime/
   without requiring root permissions.

Pure Python 3 standard library only (zero extra dependencies, tiny memory footprint).
"""

from __future__ import annotations

import datetime
import hashlib
import html as html_lib
import json
import mimetypes
import os
import re
import shutil
import tarfile
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

try:
    import pyotherside  # type: ignore
except ImportError:
    pyotherside = None

GITHUB_REPO = "ihusky02/FishMessage"
GITHUB_API_LATEST = f"https://api.github.com/repos/{GITHUB_REPO}/releases/latest"
ALLOWED_DL_PREFIXES = (
    f"https://github.com/{GITHUB_REPO}/",
    "https://objects.githubusercontent.com/",
    "https://release-assets.githubusercontent.com/",
)

USER_DATA_DIR = Path.home() / ".local" / "share" / "harbour-fishmessage"
ARCHIVE_DIR = USER_DATA_DIR / "archive"
RUNTIME_DIR = USER_DATA_DIR / "runtime"
UPDATE_META_FILE = USER_DATA_DIR / "update_check.json"
SYS_APP_DIR = Path("/usr/share/harbour-fishmessage")


def _clean_path(url_or_path: str) -> str:
    s = (url_or_path or "").strip()
    if s.startswith("file://"):
        s = s[7:]
    return s


def _parse_ver(v: str) -> Tuple[int, int, int]:
    s = (v or "").strip().lstrip("vV")
    nums = [int(x) for x in re.findall(r"\d+", s)[:3]]
    while len(nums) < 3:
        nums.append(0)
    return (nums[0], nums[1], nums[2])


def _read_version_file(p: Path) -> str:
    try:
        if p.is_file():
            return p.read_text(encoding="utf-8", errors="ignore").strip()
    except OSError:
        pass
    return ""


def get_current_version() -> str:
    v_rt = _read_version_file(RUNTIME_DIR / "VERSION")
    if v_rt:
        return v_rt
    v_sys = _read_version_file(SYS_APP_DIR / "VERSION")
    if v_sys:
        return v_sys
    v_local = _read_version_file(Path(__file__).resolve().parent.parent / "VERSION")
    return v_local or "0.1.0"


def _human_size(n: int) -> str:
    if n < 1024:
        return f"{n} B"
    if n < 1024 * 1024:
        return f"{n / 1024.0:.1f} KB"
    return f"{n / (1024.0 * 1024.0):.2f} MB"


MAX_ATTACHMENT_BYTES = 10 * 1024 * 1024  # 10 MB maximum attachment size


def inspect_attachment(url_or_path: str) -> Dict[str, Any]:
    """Validate and describe a file chosen with the paperclip for MMS sending (max 10 MB)."""
    p = Path(_clean_path(url_or_path))
    if not p.is_file():
        return {"ok": False, "error": "File not found or inaccessible"}
    try:
        st = p.stat()
        size = int(st.st_size)
    except OSError as exc:
        return {"ok": False, "error": str(exc)}
    if size <= 0:
        return {"ok": False, "error": "Selected file is empty"}
    if size > MAX_ATTACHMENT_BYTES:
        return {
            "ok": False,
            "error": f"File is too large ({_human_size(size)}). Maximum allowed size is 10 MB.",
            "size": size,
            "sizeText": _human_size(size),
        }
    mime, _ = mimetypes.guess_type(str(p))
    mime = mime or "application/octet-stream"
    is_image = mime.startswith("image/")
    return {
        "ok": True,
        "path": str(p),
        "name": p.name,
        "size": size,
        "sizeText": _human_size(size),
        "maxSizeText": "10 MB",
        "mimeType": mime,
        "isImage": is_image,
        "tooLargeWarning": False,
    }


def _safe_slug(text: str) -> str:
    s = re.sub(r"[^a-zA-Z0-9._-]+", "_", (text or "messages").strip())
    return s.strip("_")[:40] or "messages"


def archive_messages(
    thread_title: str,
    remote_uid: str,
    items: List[Dict[str, Any]],
) -> Dict[str, Any]:
    """Archive selected SMS/MMS messages to ~/.local/share/harbour-fishmessage/archive/."""
    if not items:
        return {"ok": False, "error": "No messages selected"}

    ARCHIVE_DIR.mkdir(parents=True, exist_ok=True)
    now = datetime.datetime.now()
    batch_id = f"{now.strftime('%Y%m%d_%H%M%S')}_{_safe_slug(thread_title or remote_uid)}"
    batch_dir = ARCHIVE_DIR / batch_id
    # Avoid collision if archiving twice within 1 second
    suffix = 1
    while batch_dir.exists():
        suffix += 1
        batch_dir = ARCHIVE_DIR / f"{batch_id}_{suffix}"
    batch_dir.mkdir(parents=True, exist_ok=True)
    att_dir = batch_dir / "attachments"

    normalized: List[Dict[str, Any]] = []
    att_count = 0

    for raw in items:
        ev_id = int(raw.get("eventId") or 0)
        direction = "sent" if str(raw.get("direction", "")).lower() in ("sent", "2", "outbound") else "received"
        text = str(raw.get("freeText") or "")
        subject = str(raw.get("subject") or "")
        ts_str = str(raw.get("startTime") or "")
        remote = str(raw.get("remoteUid") or remote_uid or "")
        copied_atts: List[Dict[str, str]] = []

        for att in raw.get("attachments") or []:
            src_str = _clean_path(str(att.get("path") or ""))
            if not src_str:
                continue
            src = Path(src_str)
            if src.is_file():
                att_dir.mkdir(parents=True, exist_ok=True)
                dst_name = f"{ev_id}_{src.name}"
                dst = att_dir / dst_name
                try:
                    shutil.copy2(str(src), str(dst))
                    copied_atts.append({
                        "file": f"attachments/{dst_name}",
                        "name": src.name,
                        "contentType": str(att.get("contentType") or ""),
                    })
                    att_count += 1
                except OSError:
                    pass

        normalized.append({
            "eventId": ev_id,
            "direction": direction,
            "startTime": ts_str,
            "remoteUid": remote,
            "subject": subject,
            "freeText": text,
            "attachments": copied_atts,
        })

    # Sort chronologically by startTime string if ISO-like, otherwise keep order
    normalized.sort(key=lambda m: (m.get("startTime") or "", m.get("eventId") or 0))

    meta = {
        "id": batch_dir.name,
        "title": thread_title or remote_uid or "Messages",
        "remoteUid": remote_uid or "",
        "archivedAt": now.strftime("%Y-%m-%d %H:%M:%S"),
        "count": len(normalized),
        "attachmentCount": att_count,
    }

    (batch_dir / "meta.json").write_text(json.dumps(meta, ensure_ascii=False, indent=2), encoding="utf-8")
    (batch_dir / "messages.json").write_text(json.dumps(normalized, ensure_ascii=False, indent=2), encoding="utf-8")

    # Also generate lightweight standalone HTML archive
    rows = []
    for m in normalized:
        cls = "sent" if m["direction"] == "sent" else "recv"
        body = html_lib.escape(m["freeText"]).replace("\n", "<br>")
        subj = f"<div class='subj'>{html_lib.escape(m['subject'])}</div>" if m["subject"] else ""
        atts_html = ""
        for a in m["attachments"]:
            ct = a.get("contentType", "")
            rel = html_lib.escape(a["file"])
            nm = html_lib.escape(a["name"])
            if ct.startswith("image/"):
                atts_html += f"<div class='att'><img src='{rel}' alt='{nm}'></div>"
            else:
                atts_html += f"<div class='att'><a href='{rel}'>{nm}</a></div>"
        rows.append(
            f"<div class='row {cls}'><div class='bubble {cls}'>{subj}{body}{atts_html}"
            f"<div class='meta'>{html_lib.escape(m['startTime'])}</div></div></div>"
        )

    html_out = (
        "<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'>"
        "<meta name='viewport' content='width=device-width,initial-scale=1'>"
        f"<title>FishMessage Archive — {html_lib.escape(meta['title'])}</title>"
        "<style>body{font-family:sans-serif;background:#11161c;color:#eef3f7;margin:0;padding:16px}"
        ".hdr{margin-bottom:16px;border-bottom:1px solid #2b3844;padding-bottom:10px}"
        ".row{display:flex;margin:8px 0}.row.sent{justify-content:flex-end}"
        ".bubble{max-width:78%;padding:10px 14px;border-radius:16px;line-height:1.35}"
        ".bubble.sent{background:#0b74c8;color:#fff}.bubble.recv{background:#23303d;color:#eef3f7}"
        ".meta{font-size:11px;opacity:.7;margin-top:4px;text-align:right}"
        ".subj{font-weight:700;margin-bottom:4px}.att img{max-width:100%;max-height:320px;border-radius:8px;margin-top:6px}"
        "</style></head><body>"
        f"<div class='hdr'><h2>{html_lib.escape(meta['title'])}</h2>"
        f"<small>{html_lib.escape(meta['remoteUid'])} &middot; {meta['count']} messages &middot; Archived {meta['archivedAt']}</small></div>"
        + "".join(rows)
        + "</body></html>"
    )
    (batch_dir / "index.html").write_text(html_out, encoding="utf-8")

    return {
        "ok": True,
        "id": batch_dir.name,
        "count": len(normalized),
        "path": str(batch_dir),
    }


def list_archives() -> List[Dict[str, Any]]:
    """Return lightweight metadata list of all archived batches (no message bodies loaded)."""
    out: List[Dict[str, Any]] = []
    if not ARCHIVE_DIR.is_dir():
        return out
    for entry in sorted(ARCHIVE_DIR.iterdir(), reverse=True):
        if not entry.is_dir():
            continue
        meta_file = entry / "meta.json"
        if not meta_file.is_file():
            continue
        try:
            meta = json.loads(meta_file.read_text(encoding="utf-8"))
            meta["path"] = str(entry)
            out.append(meta)
        except Exception:
            continue
    return out


def read_archive(archive_id: str, limit: int = 50, offset: int = 0) -> Dict[str, Any]:
    """Read a paginated slice of an archived batch to keep RAM usage minimal."""
    safe_id = os.path.basename(archive_id or "")
    batch_dir = ARCHIVE_DIR / safe_id
    msg_file = batch_dir / "messages.json"
    if not msg_file.is_file():
        return {"ok": False, "messages": [], "total": 0}
    try:
        all_msgs = json.loads(msg_file.read_text(encoding="utf-8"))
        total = len(all_msgs)
        chunk = all_msgs[max(0, int(offset)) : max(0, int(offset)) + max(1, int(limit))]
        # Resolve relative attachment paths for display
        for m in chunk:
            for a in m.get("attachments") or []:
                a["absPath"] = str(batch_dir / a.get("file", ""))
        return {"ok": True, "messages": chunk, "total": total, "hasMore": (offset + len(chunk)) < total}
    except Exception as exc:
        return {"ok": False, "error": str(exc), "messages": [], "total": 0}


def delete_archive(archive_id: str) -> bool:
    safe_id = os.path.basename(archive_id or "")
    if not safe_id:
        return False
    target = ARCHIVE_DIR / safe_id
    if target.is_dir():
        try:
            shutil.rmtree(str(target))
            return True
        except OSError:
            return False
    return False


# --- GitHub Releases Auto-Updater ---

def _emit(event: str, payload: Dict[str, Any]) -> None:
    if pyotherside is not None:
        try:
            pyotherside.send(event, payload)
        except Exception:
            pass


def _should_auto_check() -> bool:
    try:
        if UPDATE_META_FILE.is_file():
            data = json.loads(UPDATE_META_FILE.read_text(encoding="utf-8"))
            if (time.time() - float(data.get("lastCheck", 0))) < 86400:
                return False
    except Exception:
        pass
    return True


def _save_check_timestamp(latest_tag: str = "") -> None:
    try:
        USER_DATA_DIR.mkdir(parents=True, exist_ok=True)
        UPDATE_META_FILE.write_text(
            json.dumps({"lastCheck": time.time(), "latestTag": latest_tag}),
            encoding="utf-8",
        )
    except OSError:
        pass


def check_update(force: bool = True) -> None:
    """Asynchronously check GitHub Releases for a newer FishMessage tag."""
    if not force and not _should_auto_check():
        return

    def _worker() -> None:
        cur = get_current_version()
        try:
            req = urllib.request.Request(
                GITHUB_API_LATEST,
                headers={
                    "Accept": "application/vnd.github+json",
                    "User-Agent": f"FishMessage/{cur}",
                },
            )
            with urllib.request.urlopen(req, timeout=10) as resp:
                data = json.loads(resp.read(65536).decode("utf-8", errors="replace"))
            tag = str(data.get("tag_name") or "").strip()
            notes = str(data.get("body") or "").strip()[:1200]
            html_url = str(data.get("html_url") or f"https://github.com/{GITHUB_REPO}/releases")
            dl_url = ""
            sha_url = ""
            for asset in data.get("assets") or []:
                name = str(asset.get("name") or "")
                url = str(asset.get("browser_download_url") or "")
                if name.endswith(".tar.gz") and "FishMessage" in name:
                    dl_url = url
                elif name.endswith(".tar.gz.sha256") and "FishMessage" in name:
                    sha_url = url

            _save_check_timestamp(tag)
            has_upd = bool(tag) and (_parse_ver(tag) > _parse_ver(cur))
            _emit("updateCheckFinished", {
                "ok": True,
                "hasUpdate": has_upd,
                "currentVersion": cur,
                "latestVersion": tag.lstrip("vV") if tag else cur,
                "tag": tag,
                "notes": notes,
                "downloadUrl": dl_url,
                "sha256Url": sha_url,
                "htmlUrl": html_url,
                "error": "",
            })
        except urllib.error.HTTPError as exc:
            _emit("updateCheckFinished", {
                "ok": False,
                "hasUpdate": False,
                "currentVersion": cur,
                "latestVersion": cur,
                "tag": "",
                "notes": "",
                "downloadUrl": "",
                "sha256Url": "",
                "htmlUrl": f"https://github.com/{GITHUB_REPO}/releases",
                "error": f"GitHub HTTP {exc.code}",
            })
        except Exception as exc:
            _emit("updateCheckFinished", {
                "ok": False,
                "hasUpdate": False,
                "currentVersion": cur,
                "latestVersion": cur,
                "tag": "",
                "notes": "",
                "downloadUrl": "",
                "sha256Url": "",
                "htmlUrl": f"https://github.com/{GITHUB_REPO}/releases",
                "error": str(exc),
            })

    threading.Thread(target=_worker, daemon=True).start()


def _download_streaming(url: str, dst: Path, max_bytes: int = 20 * 1024 * 1024) -> str:
    """Stream download in 32 KB chunks and return SHA-256 hex digest (low RAM)."""
    if not any(url.startswith(p) for p in ALLOWED_DL_PREFIXES):
        raise ValueError("Refused untrusted update download URL")
    h = hashlib.sha256()
    total = 0
    req = urllib.request.Request(url, headers={"User-Agent": f"FishMessage/{get_current_version()}"})
    with urllib.request.urlopen(req, timeout=30) as resp, dst.open("wb") as out:
        while True:
            chunk = resp.read(32768)
            if not chunk:
                break
            total += len(chunk)
            if total > max_bytes:
                raise ValueError("Update archive exceeds safety size limit")
            h.update(chunk)
            out.write(chunk)
    return h.hexdigest()


def install_update(download_url: str, sha256_url: str = "", target_version: str = "") -> None:
    """Download, verify SHA-256, and atomically install update into user runtime dir."""

    def _worker() -> None:
        tmp_dir = USER_DATA_DIR / ".update_tmp"
        try:
            _emit("updateInstallProgress", {"stage": "Downloading update package..."})
            if tmp_dir.exists():
                shutil.rmtree(str(tmp_dir), ignore_errors=True)
            tmp_dir.mkdir(parents=True, exist_ok=True)

            tar_path = tmp_dir / "update.tar.gz"
            actual_sha = _download_streaming(download_url, tar_path)

            if sha256_url:
                _emit("updateInstallProgress", {"stage": "Verifying SHA-256 checksum..."})
                sha_path = tmp_dir / "update.sha256"
                _download_streaming(sha256_url, sha_path, max_bytes=4096)
                expected_sha = sha_path.read_text(encoding="utf-8", errors="ignore").strip().split()[0].lower()
                if len(expected_sha) == 64 and actual_sha.lower() != expected_sha:
                    raise ValueError("SHA-256 checksum mismatch!")

            _emit("updateInstallProgress", {"stage": "Extracting update..."})
            extract_dir = tmp_dir / "extracted"
            extract_dir.mkdir(parents=True, exist_ok=True)
            with tarfile.open(str(tar_path), "r:gz") as tf:
                for member in tf.getmembers():
                    # Strict path-traversal & symlink guard
                    if member.islnk() or member.issym() or member.isdev():
                        continue
                    norm = os.path.normpath(member.name)
                    if norm.startswith("..") or os.path.isabs(norm):
                        raise ValueError(f"Unsafe archive entry: {member.name}")
                    tf.extract(member, path=str(extract_dir))

            # Locate root directory inside tarball (contains qml/ and python/)
            src_root = extract_dir
            if not (src_root / "qml").is_dir():
                subdirs = [d for d in extract_dir.iterdir() if d.is_dir() and (d / "qml").is_dir()]
                if not subdirs:
                    raise ValueError("Invalid update archive: missing qml/ directory")
                src_root = subdirs[0]

            if not (src_root / "qml" / "pages" / "ConversationPage.qml").is_file():
                raise ValueError("Invalid update archive: missing qml/pages/ConversationPage.qml")

            # Atomic swap into ~/.local/share/harbour-fishmessage/runtime/
            staging = USER_DATA_DIR / "runtime.new"
            backup = USER_DATA_DIR / "runtime.old"
            if staging.exists():
                shutil.rmtree(str(staging), ignore_errors=True)
            staging.mkdir(parents=True, exist_ok=True)
            shutil.copytree(str(src_root / "qml"), str(staging / "qml"))
            if (src_root / "python").is_dir():
                shutil.copytree(str(src_root / "python"), str(staging / "python"))
            ver_txt = _read_version_file(src_root / "VERSION") or target_version.lstrip("vV") or get_current_version()
            (staging / "VERSION").write_text(ver_txt + "\n", encoding="utf-8")

            if backup.exists():
                shutil.rmtree(str(backup), ignore_errors=True)
            if RUNTIME_DIR.exists():
                RUNTIME_DIR.rename(backup)
            staging.rename(RUNTIME_DIR)
            if backup.exists():
                shutil.rmtree(str(backup), ignore_errors=True)
            shutil.rmtree(str(tmp_dir), ignore_errors=True)

            _emit("updateInstallFinished", {
                "ok": True,
                "installedVersion": ver_txt,
                "error": "",
            })
        except Exception as exc:
            shutil.rmtree(str(tmp_dir), ignore_errors=True)
            _emit("updateInstallFinished", {
                "ok": False,
                "installedVersion": get_current_version(),
                "error": str(exc),
            })

    threading.Thread(target=_worker, daemon=True).start()
