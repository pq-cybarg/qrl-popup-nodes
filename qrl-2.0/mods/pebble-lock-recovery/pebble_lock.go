// Copyright 2026 The QRL popup-node authors
// SPDX-License-Identifier: LGPL-3.0-only
//
// pebble_lock.go — stale-LOCK detection and recovery for a Pebble
// database that was left locked by a previous crashed gqrl process.
//
// Background
// ----------
// On macOS Docker Desktop (virtiofs) and a handful of Linux-rootless
// setups, the kernel flock() release that would normally clear
// /path/LOCK on process exit does not propagate across the
// container-host filesystem boundary reliably. The chaindata
// directory then looks "held" to the next gqrl boot, which fails
// with:
//
//     Fatal: Failed to create the protocol stack: datadir already
//     used by another process
//
// Our popup-node compose stack has worked around this with a
// Dockerfile ENTRYPOINT wrapper that rm -fs LOCK on every startup.
// That's a sledgehammer — it would also wipe a LOCK held by a
// legitimately-running sibling process. This mod replaces the
// Dockerfile hack with a targeted staleness check in Go: only clear
// the LOCK if no live process can be shown to hold its flock.
//
// Algorithm
// ---------
// Before pebble.Open:
//   1. If <dir>/LOCK exists:
//        a. Attempt a non-blocking flock(LOCK_EX|LOCK_NB) on it.
//        b. If we acquire the lock, no process was holding it —
//           the LOCK file is stale. Release our own lock and
//           remove the file. The following pebble.Open will then
//           create its own.
//        c. If the flock is held (EWOULDBLOCK), another process IS
//           running against this datadir — leave it alone and let
//           pebble.Open report the real conflict.
//   2. Same for <dir>/ancient/chain/FLOCK and
//      <dir>/ancient/state/FLOCK (go-ethereum freezer locks).
//
// Effect
// ------
// Crash recovery becomes automatic. A legitimate concurrent process
// is still refused — we only clear LOCKs that are NOT currently
// held. No behavior change on a healthy datadir.
//
// Installation
// ------------
// The install.sh patch imports this file into go-qrl's qrldb/pebble
// and inserts a call to `clearStaleLocks(file)` immediately before
// `pebble.Open(file, opt)` in New().

package pebble

import (
	"os"
	"path/filepath"
	"syscall"

	"github.com/theQRL/go-qrl/log"
)

// clearStaleLocks detects LOCK + FLOCK files under dir that are not
// currently held by any process and removes them. Called from New()
// right before pebble.Open; safe no-op when no LOCK files exist.
//
// Returns the number of stale lock files cleared so callers can log
// the event for operator visibility.
func clearStaleLocks(dir string) int {
	cleared := 0
	candidates := []string{
		filepath.Join(dir, "LOCK"),
		filepath.Join(dir, "ancient", "chain", "FLOCK"),
		filepath.Join(dir, "ancient", "state", "FLOCK"),
	}
	for _, lockPath := range candidates {
		if _, err := os.Stat(lockPath); err != nil {
			continue // no such file, nothing to do
		}
		if isStaleLock(lockPath) {
			if err := os.Remove(lockPath); err == nil {
				log.Warn("Cleared stale database lock", "path", lockPath,
					"reason", "no process held flock; previous instance crashed")
				cleared++
			}
		}
	}
	return cleared
}

// isStaleLock returns true when a non-blocking flock acquire on the
// file succeeds — which proves no other process is holding the lock
// and therefore the file is safe to remove.
//
// The acquire is immediately released before we return; the caller
// re-opens the database fresh.
func isStaleLock(path string) bool {
	fd, err := syscall.Open(path, syscall.O_RDONLY, 0)
	if err != nil {
		// If we can't even open the file, we can't prove staleness —
		// be conservative and let pebble.Open report the real error.
		return false
	}
	defer syscall.Close(fd)

	// LOCK_EX | LOCK_NB — exclusive, non-blocking.
	if err := syscall.Flock(fd, syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		// EWOULDBLOCK or EAGAIN — someone is holding it, NOT stale.
		return false
	}
	// We got it. Release immediately; caller will rm the file.
	_ = syscall.Flock(fd, syscall.LOCK_UN)
	return true
}
