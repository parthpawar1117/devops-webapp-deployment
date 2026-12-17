# Merge conflict write-up

## What happened

`feat/security` and `feat/monitoring` both started from the same version of
`main`, and both changed `scripts/setup.sh`. The conflict was planned: the
security pull request (#4) was merged first, so that the monitoring pull
request (#5) would clash with it.

Running `git merge origin/main` on `feat/monitoring` gave:

```
Auto-merging scripts/setup.sh
CONFLICT (content): Merge conflict in scripts/setup.sh
Automatic merge failed; fix conflicts and then commit the result.
```

Git could not choose between the two versions in four places. For example, in
the list of steps to run:

```
    configure_nginx
<<<<<<< HEAD
    install_monitoring
=======
    secure_ssh
    configure_firewall
>>>>>>> origin/main
    verify
```

The lines under `HEAD` came from `feat/monitoring`. The lines under `=======`
came from `main`.

## How it was resolved

The server needs both features, so both sides were kept:

| Place in `setup.sh` | Resolution |
|---|---|
| Constants | Kept the log folder and the certificate paths |
| Package list | Combined: `openssl ufw logrotate` |
| Functions | Kept all three new functions |
| Steps in `main()` | Security first, then monitoring |

## A problem Git did not report

The health check used `http://127.0.0.1/health`, but the security branch made
HTTP redirect to HTTPS. The files did not overlap, so Git saw no conflict, but
the health check would have failed. The address was changed to `https://` and
`curl` was told to trust the server's certificate.

## How the result was checked

- ShellCheck found no problems
- `setup.sh` ran successfully on the server
- The 10 health check tests passed
- The health check reported `OK`, then `WARN` while the app was stopped

## What we learned

Removing the conflict markers is not enough. The merged code must be run,
because two changes can each be correct and still not work together.
