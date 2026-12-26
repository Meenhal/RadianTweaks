import fs from "node:fs";
import { constants } from "node:os";
import { flock, mkdirAt, type Name, openAt, openFileAt, sizeAt as statSizeAt, unlinkAt } from "./libc.ts";
import { codeOf, errnoOf, uid } from "./paths.ts";

const { O_RDONLY, O_WRONLY, O_RDWR, O_CREAT, O_TRUNC, O_APPEND, O_NOFOLLOW, O_DIRECTORY, O_NONBLOCK } = fs.constants;
export { O_RDONLY, O_WRONLY, O_RDWR, O_CREAT, O_TRUNC, O_APPEND, O_NOFOLLOW, O_NONBLOCK };
const { ELOOP, ENOTDIR } = constants.errno;
const CREATE_RETRIES = 4;

export class PathError extends Error {
  constructor(message = "an unsafe path") {
    super(message);
  }
}

export type Dir = { fd: number };

export function notFound(error: unknown): boolean {
  return codeOf(error) === "ENOENT";
}

export function close(fd: number | undefined): void {
  if (fd === undefined) return;
  try {
    fs.closeSync(fd);
  } catch {}
}

export function closeDir(dir: Dir | undefined): void {
  close(dir?.fd);
}

function openDir(open: () => number, label: string): Dir {
  try {
    return { fd: open() };
  } catch (error) {
    const errno = errnoOf(error);
    if (errno === ELOOP || errno === ENOTDIR) throw new PathError(`${label} is a symbolic link or not a folder`);
    throw error;
  }
}

function checkPrivateDir(fd: number, label: string): void {
  const info = fs.fstatSync(fd);
  if (!info.isDirectory()) throw new PathError(`${label} isn't a folder`);
  if (info.uid !== uid()) throw new PathError(`${label} belongs to another user`);
  if ((info.mode & 0o077) !== 0) throw new PathError(`${label} must be private (mode 0700)`);
}

function mkdirQuietly(dir: Dir, name: string): void {
  try {
    mkdirAt(dir.fd, name, 0o700);
  } catch (error) {
    if (codeOf(error) !== "EEXIST") throw error;
  }
}

function openChild(dir: Dir, name: string, create: boolean): Dir {
  if (create) mkdirQuietly(dir, name);
  return openDir(() => openAt(dir.fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW, 0), name);
}

export function openPrivate(root: string, parts: string[], create: boolean): Dir {
  let dir: Dir;
  try {
    dir = openDir(() => fs.openSync(root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW), root);
  } catch (error) {
    if (notFound(error)) throw new PathError(`${root} doesn't exist`);
    throw error;
  }
  try {
    if (fs.fstatSync(dir.fd).uid !== uid()) throw new PathError(`${root} belongs to another user`);
    for (const part of parts) {
      const child = openChild(dir, part, create);
      closeDir(dir);
      dir = child;
      checkPrivateDir(dir.fd, part);
    }
    return dir;
  } catch (error) {
    closeDir(dir);
    throw error;
  }
}

function openRetrying(dir: Dir, name: string, flags: number): number {
  let retries = flags & O_CREAT ? CREATE_RETRIES : 0;
  for (;;) {
    try {
      const fd = openFileAt(dir.fd, name, flags, 0o600);
      if (fd === null) throw new PathError();
      return fd;
    } catch (error) {
      if (!notFound(error) || retries === 0) throw error;
      retries -= 1;
    }
  }
}

export function openPrivateFile(name: string, dir: Dir, flags: number): number {
  const fd = openRetrying(dir, name, flags);
  try {
    const info = fs.fstatSync(fd);
    if (!info.isFile() || info.uid !== uid()) throw new PathError(`${name} isn't a regular file of yours`);
    if ((info.mode & 0o077) !== 0) fs.fchmodSync(fd, 0o600);
    return fd;
  } catch (error) {
    close(fd);
    throw error;
  }
}

export function takeLock(name: string, dir: Dir): number | undefined {
  const fd = openPrivateFile(name, dir, O_RDWR | O_CREAT);
  try {
    if (flock(fd, true, false)) return fd;
  } catch (error) {
    close(fd);
    throw error;
  }
  close(fd);
  return undefined;
}

export function unlinkQuietly(name: Name, dir: Dir): void {
  try {
    unlinkAt(dir.fd, name);
  } catch (error) {
    if (!notFound(error)) throw error;
  }
}

export function sizeAt(dir: Dir, name: Name): number {
  return statSizeAt(dir.fd, name);
}

export function readFd(fd: number, limit: number): Buffer {
  const chunks: Buffer[] = [];
  let total = 0;
  while (total < limit) {
    const chunk = Buffer.allocUnsafe(Math.min(limit - total, 65536));
    let got: number;
    try {
      got = fs.readSync(fd, chunk, 0, chunk.length, null);
    } catch (error) {
      if (codeOf(error) === "EINTR") continue;
      throw error;
    }
    if (got === 0) break;
    chunks.push(chunk.subarray(0, got));
    total += got;
  }
  return Buffer.concat(chunks);
}

export function readPrivate(name: string, dir: Dir, limit: number): Buffer | undefined {
  let fd: number;
  try {
    fd = openPrivateFile(name, dir, O_RDONLY);
  } catch (error) {
    if (notFound(error)) return undefined;
    throw error;
  }
  try {
    const raw = readFd(fd, limit + 1);
    if (raw.length > limit) throw new PathError(`${name} is too large`);
    return raw;
  } finally {
    close(fd);
  }
}
