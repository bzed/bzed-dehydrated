# Change log

## [3.1.0](https://github.com/bzed/bzed-dehydrated/tree/3.1.0) (2026-12-07)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/3.0.0...3.1.0)

This release changes only the documentation and the CI. The module code does not change.

Changes:

- The documentation now follows ASD-STE100 Simplified Technical English. This
  applies to `README.md`, `REFERENCE.md` and the puppet-strings comments.
- The documentation now matches the code. The corrections include the supported
  Puppet versions, the systemd timer, the PFX options and the
  `dehydrated_csr` parameters.
- The `certificate` parameter of `dehydrated_key` now shows its description
  in `REFERENCE.md`.
- `dehydrated::params` and `dehydrated::setup::requests` are now marked
  `@api private`. Do not use them in your own code.
- CI builds and publishes the [HTML documentation](https://bzed.github.io/bzed-dehydrated/)
  on GitHub Pages for each push to `master`.
- `AGENTS.md` describes the documentation rules for contributors.

## [3.0.0](https://github.com/bzed/bzed-dehydrated/tree/3.0.0) (2026-12-06)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/2.0.3...3.0.0)

**Breaking changes**: ECDSA P-256 and RSA keys below 3072 bits are not accepted anymore.

Chrome [announced](https://blog.google/security/keeping-https-connections-safe-in-chrome/) that it will stop trusting
CA keys using ECDSA P-256 as of March 15, 2027, and strongly encourages website
operators to migrate their own server keys away from P-256 as well. This release
enforces that for all certificates managed by this module (see below).

**Upgrading**: the `dehydrated_key` type gained a new `certificate`
parameter. Puppet server does not reload Ruby types from modules on its own, so
after deploying this release run `puppet generate types --force` for each
environment if you use environment isolation (stale
`.resource_types/dehydrated_key.pp` files), and reload or restart puppetserver
(or flush its environment cache). Otherwise catalogs fail with
`no parameter named 'certificate' ... on Dehydrated_key[...]`.

Changes:

- `Dehydrated::Algorithm` no longer accepts `prime256v1`; supported are `rsa`
  and `secp384r1`. Configuring `prime256v1` fails catalog compilation.
- `key_size` (`dehydrated`, `dehydrated::certificate`) must be >= 3072
  (the default stays 3072). Smaller values fail catalog compilation.
- `dehydrated_key` rotates existing keys that are RSA < 3072 bits or not on
  `secp384r1`, logging a warning. Weak EC keys are always replaced by
  `secp384r1` keys, never by RSA keys (even though `rsa` is the default
  algorithm); weak RSA keys use the configured algorithm and `key_size`.
  The rotation is staged: the new key is written to `<key>.next`, the CSR is
  created from it and a new certificate is requested, while services keep
  using the current key and certificate. Once the new certificate has been
  transferred, key, certificate, chain and pfx files are replaced in the same
  Puppet run.
- `Dehydrated::Certificate::Deploy[$dn]` is now declared for every
  certificate, also before the first certificate has been issued, and is the
  recommended refresh target for services: it only sends refresh events when
  the deployed files change. `Dehydrated::Certificate[$dn]` also refreshes on
  CSR or staged key changes.
- New keys are created with mode 0600 before their file permissions are
  managed.
- The dehydrated host refuses to sign CSRs with RSA keys < 3072 bits, P-256 or
  other EC curves, or unsupported key types. Rejected requests are reported as
  `CRITICAL` in the monitoring status file.
- Fix `dehydrated_csr` default `digest` (symbol was rejected by OpenSSL).
- The CSR `digest` only accepts SHA256, SHA384 and SHA512 (default).
  MD2/4/5, SHA1 and SHA224 fail catalog compilation.
- `dh_param_size` must be >= 2048. Existing DH params whose size differs from
  the configured one (e.g. 1024 bit) are regenerated.
- The ACMEv1 CAs `production` and `staging` were removed from
  `letsencrypt_cas`, Let's Encrypt shut that API down in 2021. Configuring them
  fails with a clear message; the dehydrated host skips requests for unknown
  CAs with a warning instead of failing its catalog.
- Fix `dehydrated_environment` variables (e.g. DNS API credentials) leaking
  from one request into the hooks of all following requests on the
  dehydrated host.
- Fix the job runner crashing (or running the domain validation hook without
  arguments) when `dehydrated_domain_validation_hook_script` was used (broken
  since 2.0.3); the hook now gets the domain names as arguments.
- Fix the dehydrated host signing the previously stored CSR when the
  certificate's SANs (or CA/dn) and its CSR changed in the same run: the
  issued certificate carried the old names and a second one was requested a
  run later ([#49](https://github.com/bzed/bzed-dehydrated/issues/49)).
- Supported operating systems updated to non-EOL releases: Debian 12/13,
  Ubuntu 22.04/24.04, RHEL 8/9/10, CentOS Stream 9/10, AlmaLinux/Rocky/Oracle
  Linux 8/9, SLES 15, Windows Server 2016/2019/2022 and Windows 11.
- PFX files (Windows) are not rebuilt while the certificate does not match the
  private key, instead of failing the run.
- The dehydrated job runner logs to the journal with proper priorities: debug
  for the commands it runs, info for renewal decisions, warning for the run
  summary when requests failed and error for failures. Every run ends with a
  summary line. The new
  `dehydrated::job_runner_log_level` parameter (`debug`, `info`, `warning`,
  `error`; default `info`) sets the level, and the systemd unit logs under
  `SyslogIdentifier=dehydrated-job-runner`.
- New `dehydrated::job_runner_ruby` parameter: the systemd unit now runs the
  job runner with that interpreter instead of relying on the
  `#!/usr/bin/env ruby` shebang resolving `ruby` through the unit's `PATH`. It
  defaults to `/opt/puppetlabs/puppet/bin/ruby` when the agent runs from a
  puppetlabs/openvox installation and to `/usr/bin/ruby` otherwise.

## [2.0.3](https://github.com/bzed/bzed-dehydrated/tree/2.0.3) (2025-10-15)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/2.0.2...2.0.3)

## [2.0.2](https://github.com/bzed/bzed-dehydrated/tree/2.0.2) (2025-10-02)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/2.0.1...2.0.2)

## [2.0.1](https://github.com/bzed/bzed-dehydrated/tree/2.0.1) (2025-07-09)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/2.0.0...2.0.1)

## [2.0.0](https://github.com/bzed/bzed-dehydrated/tree/2.0.0) (2025-05-28)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/1.0.1...2.0.0)
**Important**: OCSP Support was removed!

## [1.0.1](https://github.com/bzed/bzed-dehydrated/tree/1.0.1) (2024-12-12)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/1.0.0...1.0.1)

## [1.0.0](https://github.com/bzed/bzed-dehydrated/tree/1.0.0) (2024-10-10)

The puppet.run conference release.
**IMPORTANT**: Update to and run 0.1.11 before updating to 1.0.0

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.10...1.0.0)

## [0.1.11](https://github.com/bzed/bzed-dehydrated/tree/0.1.11) (2024-06-11)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.10...0.1.11)

## [0.1.10](https://github.com/bzed/bzed-dehydrated/tree/0.1.10) (2024-06-11)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.9...0.1.10)

## [0.1.9](https://github.com/bzed/bzed-dehydrated/tree/0.1.9) (2021-12-09)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.8...0.1.9)

## [0.1.8](https://github.com/bzed/bzed-dehydrated/tree/0.1.8) (2020-08-07)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.7...0.1.8)

## [0.1.7](https://github.com/bzed/bzed-dehydrated/tree/0.1.7) (2019-10-02)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.6...0.1.7)

## [0.1.6](https://github.com/bzed/bzed-dehydrated/tree/0.1.6) (2019-01-07)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.5...0.1.6)

## [0.1.5](https://github.com/bzed/bzed-dehydrated/tree/0.1.5) (2018-11-13)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.4...0.1.5)

## [0.1.4](https://github.com/bzed/bzed-dehydrated/tree/0.1.4) (2018-11-02)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.3...0.1.4)

## [0.1.3](https://github.com/bzed/bzed-dehydrated/tree/0.1.3) (2018-10-18)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.2...0.1.3)

## [0.1.2](https://github.com/bzed/bzed-dehydrated/tree/0.1.2) (2018-10-17)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.1...0.1.2)

## [0.1.1](https://github.com/bzed/bzed-dehydrated/tree/0.1.1) (2018-10-15)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/0.1.0...0.1.1)

## [0.1.0](https://github.com/bzed/bzed-dehydrated/tree/0.1.0) (2018-10-14)

[Full Changelog](https://github.com/bzed/bzed-dehydrated/compare/2585dcb0c7cfc5d9848fc90b18f006de54be56bb...0.1.0)



\* *This Changelog was automatically generated by [github_changelog_generator](https://github.com/skywinder/Github-Changelog-Generator)*
