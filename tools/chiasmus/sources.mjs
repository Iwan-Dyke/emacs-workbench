// The trace CLI reads saved files under its current directory. It never invokes
// project code or asks Chiasmus to discover files, plugins or caches.
import { execFileSync } from "node:child_process";
import {
  closeSync, constants, existsSync, fstatSync, openSync, readFileSync, realpathSync
} from "node:fs";
import { basename, dirname, extname, isAbsolute, join, relative, sep } from "node:path";

const families = [
  ["el"], ["py", "pyw"], ["go"], ["rs"],
  ["js", "mjs", "cjs", "jsx", "ts", "tsx", "mts", "cts"],
  ["clj", "cljs", "cljc"], ["scm", "ss", "sld", "sls", "sps"], ["rkt"],
  ["lisp", "lsp", "cl", "asd"]
];
const limit = "Trace at most 400 files and 8 MiB. Run from a package directory or name fewer files.";
const excluded = /(^|\/)(\.|id_(rsa|ed25519|ecdsa|dsa)|(secret|secrets|credentials|passwords|authinfo|kubeconfig|local\.el|private)([./_-]|$)|(node_modules|vendor|dist|build|target)\/)/i;
const unsafe = /[\p{Cc}\p{Cf}\uFFFD]/u;

// Stable, non-sensitive causes for the editor. Never pass raw Git or parser errors.
export class SourceError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

function family(path) {
  const ext = extname(path).slice(1).toLowerCase();
  return families.find(group => group.includes(ext));
}

function tracked(source, data) {
  const extensions = data ? ["py", "pyw", "sql"] : source ? family(source) : families.flat();
  if (!extensions) throw new SourceError(72, "Unsupported source type. Try a supported code file.");
  try {
    // The standalone CLI can also run inside a Git hook. Never let another
    // checkout's index select untracked files from this directory.
    const env = { ...process.env, GIT_TERMINAL_PROMPT: "0", GIT_NO_LAZY_FETCH: "1" };
    for (const key of ["GIT_DIR", "GIT_COMMON_DIR", "GIT_WORK_TREE", "GIT_IMPLICIT_WORK_TREE",
                       "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES",
                       "GIT_PREFIX", "GIT_LITERAL_PATHSPECS", "GIT_NOGLOB_PATHSPECS",
                       "GIT_GLOB_PATHSPECS", "GIT_ICASE_PATHSPECS"]) delete env[key];
    const paths = execFileSync("git", [
      "-c", "core.fsmonitor=false", "ls-files", "--cached", "-z", "--",
      ...extensions.map(ext => ":(icase)*." + ext),
      ...(extensions.includes("go") ? ["go.mod", "*/go.mod"] : [])
    ], { env, encoding: "utf8", maxBuffer: 4_000_000, timeout: 5000, stdio: ["ignore","pipe","pipe"] });
    return paths.split("\0").filter(Boolean);
  } catch (err) {
    if (err.code === "ENOBUFS") throw new SourceError(70, limit);
    throw new SourceError(68, "Cannot list tracked files. Run in a Git project or name the files explicitly.");
  }
}

function checkedPath(path) {
  const name = relative(process.cwd(), path);
  if (!name || isAbsolute(name) || name === ".." || name.startsWith(".." + sep))
    throw new Error("Keep all files inside the current project.");
  if (unsafe.test(name) || excluded.test(name) || realpathSync(name) !== join(process.cwd(), name))
    throw new Error("Excluded path or symbolic link.");
  for (let dir = dirname(name); dir !== "."; dir = dirname(dir)) {
    if (existsSync(join(dir, ".git"))) throw new Error("Nested checkout excluded.");
  }
  return name;
}

function readSource(name, remaining) {
  const fd = openSync(name, constants.O_RDONLY | constants.O_NONBLOCK | constants.O_NOFOLLOW);
  try {
    const stat = fstatSync(fd);
    if (!stat.isFile() || stat.size > 2_000_000)
      throw new Error("Expected a regular source file up to 2 MB.");
    if (stat.size > remaining) throw new SourceError(70, limit);
    const data = readFileSync(fd);
    if (data.length !== stat.size || data.includes(0))
      throw new Error("Binary file or size changed during trace.");
    return { path: name, content: new TextDecoder("utf8", { fatal: true }).decode(data) };
  } finally {
    closeSync(fd);
  }
}

export function readSources(source, files, blocked, data = false) {
  if (source === "") throw new Error("Specify a non-empty --source file.");
  if (source && files.length) throw new Error("Choose --source or an explicit list of files.");
  const explicit = files.length > 0;
  const active = source && checkedPath(source);
  const names = explicit ? files : tracked(active, data);
  if (active && !names.includes(active))
    throw new SourceError(71, "This file is untracked. Add it to Git or name files explicitly with workbench trace.");
  const inputs = [], modules = new Map(), seen = new Set();
  let remaining = 8 * 1024 * 1024, skipped = 0;
  for (const path of names) {
    try {
      if (blocked.has(path)) throw new Error("Path excluded by the editor.");
      const name = checkedPath(path);
      if (seen.has(name)) throw new Error("Duplicate input file.");
      if (seen.size >= 400) throw new SourceError(70, limit);
      const input = readSource(name, remaining);
      if (basename(name) === "go.mod") {
        const module = /^\s*module[ \t]+"?([^\s"]+)/m.exec(input.content)?.[1];
        if (!module || unsafe.test(module)) throw new Error("Invalid go.mod module directive.");
        modules.set(name, module);
      } else inputs.push(input);
      seen.add(name);
      remaining -= Buffer.byteLength(input.content);
    } catch (err) {
      // Never silently drop the user's file, explicit inputs or the tail of a large graph.
      if (explicit || path === active || err instanceof SourceError) throw err;
      skipped++;
    }
  }
  if (!inputs.length) throw new SourceError(69, "No eligible tracked source files in this directory.");
  // Chiasmus call facts can contain only bare names, without the file
  // that made the call. Keep unrelated languages apart before extraction.
  const groups = Map.groupBy(inputs, file => family(file.path));
  return { groups, modules, skipped };
}
