#!/usr/bin/env python3
"""
Publish a GitHub release for Record Player: work out the version, write the
changelog from the commits since the last release, and attach the unsigned
iPhone .ipa and the Mac .dmg.

Runs on GitHub Actions after both builds have finished. It is also safe to run
locally to preview what the next release would say:

    python3 scripts/make_release.py --dry-run

Version rules:
  - --bump patch  bug fixes          1.0.0 -> 1.0.1
  - --bump minor  small features/UI  1.0.0 -> 1.1.0
  - --bump major  large features     1.0.0 -> 2.0.0
  - --bump auto   higher of a patch bump and the VERSION file
  - --tag vX.Y.Z  force an exact version (tag pushes and the workflow)
  - --plan-only   compute the version, write it to VERSION (and RELEASE_TAG
                  when GITHUB_ENV is set) before the build, then exit
"""

import argparse
import glob
import hashlib
import json
import os
import re
import subprocess
import sys


def gh_api(path, method=None, **params):
    """Call the GitHub API. Without a method it is a GET, so params go in the
    query string; with a method they become body fields."""
    cmd = ["gh", "api"]
    if method:
        cmd += ["-X", method, path]
        for key, value in params.items():
            cmd += ["-f", f"{key}={value}"]
    else:
        if params:
            query = "&".join(f"{key}={value}" for key, value in params.items())
            path = f"{path}?{query}"
        cmd.append(path)
    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"gh api {path} failed:\n{result.stderr}")
    return json.loads(result.stdout or "{}")


def gh_cli(*args):
    result = subprocess.run(["gh", *args], capture_output=True, text=True)
    if result.returncode != 0:
        sys.exit(f"gh {' '.join(args)} failed:\n{result.stderr}")
    return result.stdout


def version_from_repo():
    """Read VERSION."""
    try:
        text = open("VERSION", encoding="utf-8").read().strip()
        if text:
            return text
    except OSError:
        pass
    return None


def default_repo():
    """GITHUB_REPOSITORY on Actions; otherwise owner/name from the origin remote."""
    repo = os.environ.get("GITHUB_REPOSITORY")
    if repo:
        return repo
    result = subprocess.run(["git", "remote", "get-url", "origin"], capture_output=True, text=True)
    if result.returncode == 0:
        match = re.search(r"github\.com[:/]([^/\s]+)/([^/\s]+?)(?:\.git)?$", result.stdout.strip())
        if match:
            return f"{match.group(1)}/{match.group(2)}"
    return None


def resolve_asset(explicit, pattern, default, dry_run):
    """Use the explicit path, else the versioned default, else (for a preview)
    the newest matching file in dist/."""
    if explicit:
        return explicit
    if os.path.exists(default):
        return default
    if dry_run:
        matches = sorted(glob.glob(pattern))
        if matches:
            return matches[-1]
    return default


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def normalise(tag):
    match = re.search(r"[vV]?(\d+(?:\.\d+)*)", tag or "")
    return match.group(1) if match else None


def version_tuple(version):
    parts = [int(p) for p in version.split(".")]
    while len(parts) < 3:
        parts.append(0)
    return tuple(parts)


def bump_patch(version):
    major, minor, patch = version_tuple(version)
    return f"{major}.{minor}.{patch + 1}"


def bump_minor(version):
    major, minor, _ = version_tuple(version)
    return f"{major}.{minor + 1}.0"


def bump_major(version):
    major, _, _ = version_tuple(version)
    return f"{major + 1}.0.0"


def next_version(repo, bump):
    """Work out the next version from the latest release and the bump choice."""
    releases = [r for r in gh_api(f"repos/{repo}/releases", per_page=100) if not r.get("draft")]
    if not releases:
        return normalise(version_from_repo()) or "1.0.0"
    latest = normalise(releases[0]["tag_name"]) or "0.0.0"
    if bump == "major":
        return bump_major(latest)
    if bump == "minor":
        return bump_minor(latest)
    if bump == "patch":
        return bump_patch(latest)
    bumped = bump_patch(latest)
    declared = normalise(version_from_repo() or "")
    return declared if declared and version_tuple(declared) > version_tuple(bumped) else bumped


def commits_since(repo, tag, sha):
    result = subprocess.run(["gh", "api", f"repos/{repo}/compare/{tag}...{sha}?per_page=100"], capture_output=True, text=True)
    if result.returncode == 0:
        return json.loads(result.stdout or "{}").get("commits", [])
    # Local preview before a push: the commit may not be on GitHub yet, so read
    # the same range from the local git history.
    log = subprocess.run(["git", "log", "--reverse", "--format=%H%x00%s%x00%b%x1e", f"{tag}..{sha}"],
                         capture_output=True, text=True)
    if log.returncode == 0 and log.stdout.strip():
        commits = []
        for entry in log.stdout.split("\x1e"):
            parts = [part.strip("\n") for part in entry.strip().split("\x00")]
            if len(parts) >= 2 and parts[0]:
                message = parts[1] + (("\n\n" + parts[2]) if len(parts) > 2 and parts[2] else "")
                commits.append({"sha": parts[0], "commit": {"message": message}})
        if commits:
            return commits
    sys.exit(f"gh api repos/{repo}/compare/{tag}...{sha} failed:\n{result.stderr}")


def all_commits(repo, sha, limit=50):
    return gh_api(f"repos/{repo}/commits", sha=sha, per_page=limit)


def build_changelog(commits):
    pulls, direct = [], []
    for commit in commits:
        message = (commit["commit"]["message"] or "").strip()
        subject = message.split("\n")[0]
        match = re.search(r"\(#(\d+)\)", subject) or re.search(r"Merge pull request #(\d+)", message)
        if match:
            pulls.append((int(match.group(1)), subject, commit["sha"][:7]))
        else:
            direct.append((subject, commit["sha"][:7]))

    lines = []
    if pulls:
        lines.append("### Merged pull requests")
        for number, subject, sha in sorted(pulls, key=lambda x: -x[0]):
            lines.append(f"- [#{number}](https://github.com/{os.environ.get('GITHUB_REPOSITORY', '')}/pull/{number}) {subject} (`{sha}`)")
        lines.append("")
    if direct:
        lines.append("### Changes")
        for subject, sha in direct:
            lines.append(f"- {subject} (`{sha}`)")
        lines.append("")
    if not lines:
        lines.append("- No recorded changes.")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ipa", default="", help="path to the unsigned .ipa (default: dist/RecordPlayer-<version>-unsigned.ipa)")
    parser.add_argument("--dmg", default="", help="path to the Mac .dmg (default: dist/RecordPlayer-Mac-<version>.dmg)")
    parser.add_argument("--repo", default=default_repo())
    parser.add_argument("--sha", default=os.environ.get("GITHUB_SHA"))
    parser.add_argument("--bump", choices=["auto", "patch", "minor", "major"], default="auto",
                        help="which number to bump from the latest release (auto = higher of patch bump and VERSION)")
    parser.add_argument("--tag", default="", help="force an exact version tag, e.g. v1.1.0 (or V1.1.0)")
    parser.add_argument("--plan-only", action="store_true",
                        help="compute the version, write it to VERSION and exit (no build or release)")
    parser.add_argument("--dry-run", action="store_true", help="print the release instead of publishing it")
    args = parser.parse_args()

    if not args.repo:
        sys.exit("error: no repository. Set GITHUB_REPOSITORY or pass --repo owner/name")
    if not args.sha:
        args.sha = subprocess.run(["git", "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()

    forced_tag = normalise(args.tag or "")
    if args.plan_only:
        version = forced_tag or next_version(args.repo, args.bump)
        if not version:
            sys.exit("error: could not work out a version")
        tag = f"v{version}"
        with open("VERSION", "w", encoding="utf-8") as f:
            f.write(version + "\n")
        env_path = os.environ.get("GITHUB_ENV")
        if env_path:
            with open(env_path, "a", encoding="utf-8") as f:
                f.write(f"RELEASE_TAG={tag}\n")
        print(f"Build version: {tag}")
        return

    releases = [r for r in gh_api(f"repos/{args.repo}/releases", per_page=100) if not r.get("draft")]
    previous = releases[0] if releases else None

    if forced_tag:
        version = forced_tag
        commits = commits_since(args.repo, previous["tag_name"], args.sha) if previous else all_commits(args.repo, args.sha)
    elif previous:
        commits = commits_since(args.repo, previous["tag_name"], args.sha)
        if not commits:
            print(f"Nothing to release: no commits since {previous['tag_name']}.")
            return
        version = next_version(args.repo, args.bump)
    else:
        version = normalise(version_from_repo()) or "1.0.0"
        commits = all_commits(args.repo, args.sha)

    tag = f"v{version}"
    ipa_path = resolve_asset(args.ipa, "dist/RecordPlayer-*-unsigned.ipa",
                             f"dist/RecordPlayer-{version}-unsigned.ipa", args.dry_run)
    dmg_path = resolve_asset(args.dmg, "dist/RecordPlayer-Mac-*.dmg",
                             f"dist/RecordPlayer-Mac-{version}.dmg", args.dry_run)
    ipa_name = os.path.basename(ipa_path)
    dmg_name = os.path.basename(dmg_path)

    for label, path in (("IPA", ipa_path), ("DMG", dmg_path)):
        if not os.path.exists(path) and not args.dry_run:
            sys.exit(f"error: {label} not found at {path} — run scripts/build_ios.sh and scripts/build_mac.sh first")

    body = "\n".join([
        f"## Record Player {tag}",
        "",
        build_changelog(commits),
        "---",
        "",
        f"Built on GitHub Actions (macOS runner) from commit `{args.sha[:7]}`.",
        "",
        f"**Mac** — open `{dmg_name}` and drag `RecordPlayer.app` to Applications. "
        "The app is ad-hoc signed, not notarized: right-click → Open the first time, or run "
        "`xattr -dr com.apple.quarantine /Applications/RecordPlayer.app`. Requires macOS 14 or later.",
        "",
        f"**iPhone** — sideload `{ipa_name}` with Sideloadly or AltStore using your own Apple ID. "
        "It is unsigned and will not install by itself. Requires iOS 17 or later. "
        "Bundle ID: `com.pandauprising.recordplayer`.",
        "",
        "Both apps need Spotify Premium, the Spotify app, and your own Spotify developer Client ID "
        "with the redirect URI `record-player-login://spotify-callback`. See the README for setup steps.",
        "",
    ])

    assets = []
    for name, path in ((dmg_name, dmg_path), (ipa_name, ipa_path)):
        if os.path.exists(path):
            size = os.path.getsize(path)
            checksum = sha256_of(path)
            assets.append(f"`{name}` — {size / 1024 / 1024:.1f} MB · sha256 `{checksum}`")
        else:
            assets.append(f"`{name}` — not built yet (preview only)")
    body += "\n" + "\n\n".join(assets) + "\n"

    if args.dry_run:
        print(f"Next release: {tag} ({len(commits)} commits since the previous release)\n")
        print(body)
        return

    existing = next((r for r in releases if r["tag_name"] == tag), None)
    if existing:
        gh_api(f"repos/{args.repo}/releases/{existing['id']}", method="PUT", body=body, name=f"Record Player {tag}")
        gh_cli("release", "upload", tag, ipa_path, dmg_path, "--clobber")
        print(f"Updated release {tag} with a new IPA and DMG.")
    else:
        gh_cli("release", "create", tag, ipa_path, dmg_path,
               "--title", f"Record Player {tag}", "--notes", body, "--target", args.sha)
        print(f"Created release {tag}.")


if __name__ == "__main__":
    main()
