# Job Runner Logging Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `files/dehydrated_job_runner.rb` explain in the systemd journal what it decided for every request and why, without changing what it does.

**Architecture:** First pin the current behavior with black-box specs that run the script as a subprocess against a fake `dehydrated` in a temp directory. Then replace the ad-hoc `debug_log`/`puts` with a stdlib `Logger` that writes journald priority prefixes (`<3>`…`<7>`) when running under systemd. Finally restructure `handle_request` so the renewal decision is computed as a list of human-readable reasons that are logged. The status file and monitoring file formats stay byte-compatible.

**Tech Stack:** The runner runs on the Ruby that ships with the agent package (`/opt/puppetlabs/puppet/bin/ruby` from the openvox-agent deb), Puppet/OpenVox 8 or newer. Ruby stdlib only (`logger`, `json`, `open3`, `openssl`), rspec via `bundle exec rspec`, Puppet for the systemd unit in `manifests/setup/dehydrated_host.pp`. CI runs the runner specs against the openvox-agent 8 and 9 debs.

**Spec:** No separate design doc. Requirements from the user (2026-12-05): "the runner is running as a systemd service/timer now - we should add more and appropriate logging. plan a redesign with logging in mind. ensure that the functionality stays the same otherwise."

## Global Constraints

- Functional behavior must not change: same files written/deleted in the same order, same `dehydrated` invocations, same `status.json` and `monitoring.status` content, same exit behavior (an unexpected exception still aborts the run with a non-zero exit).
- The runner stays a single self-contained file deployed via `source => 'puppet:///modules/dehydrated/dehydrated_job_runner.rb'`; Ruby stdlib only, no gems.
- Must run on the Ruby shipped in the openvox-agent 8 and 9 deb packages. System Ruby is not a target; Puppet 8 is the minimum (already in `metadata.json`), so nothing older than Ruby 3.2 needs support.
- `logger` is a bundled gem from Ruby 3.5 on, not a default gem. The agent package ships it (Puppet depends on it), and the deb CI job proves it.
- `--debug` keeps working and means log level debug.
- Values of `dehydrated_environment` (DNS API credentials) must never be logged at any level; only variable names.
- Default log level: info. Log level override: `DEHYDRATED_LOG_LEVEL` environment variable (`debug`, `info`, `warning`/`warn`, `error`, case-insensitive); `--debug` wins over the variable.
- Journald priority mapping: debug `<7>`, info `<6>`, warning `<4>`, error `<3>`. Prefixes only when `ENV['JOURNAL_STREAM']` is set; otherwise `YYYY-MM-DD HH:MM:SS LEVEL message`.
- rubocop and puppet-lint clean; `bundle exec rake validate lint check` passes (REFERENCE.md regenerated if manifests change).

## Review Focus

1. Multi-line messages (hook stderr, dehydrated output) under journald: every line needs its own `<N>` prefix, otherwise continuation lines are stored as info. → Task 2 test `prefixes every line of a multi-line message`.
2. A secret in `dehydrated_environment` must not appear in the output even with `--debug`. → Task 3 test `never logs environment values`.
3. Invalid `DEHYDRATED_LOG_LEVEL` (e.g. `verbose`) must fall back to info with one warning line, not crash the run. → Task 2 test `falls back to info on invalid level`.
4. A stored certificate that exists but cannot be parsed must produce a distinct reason (`certificate unreadable`) rather than being reported as missing. → Task 3 test `logs unreadable certificate`.
5. An unexpected exception inside one request must be logged with the `[fqdn/dn]` context before the run aborts (abort behavior unchanged). → Task 4 test `logs unexpected exceptions with request context`.

---

### Task 1: Characterization specs for the current runner

Pin today's behavior before touching the code. All later tasks must keep these green without modifying their assertions (log assertions are added separately).

**Files:**
- Create: `spec/support/job_runner_sandbox.rb`
- Create: `spec/unit/files/dehydrated_job_runner_behavior_spec.rb`

**Interfaces:**
- Produces: `JobRunnerSandbox` (used by Tasks 3 and 4):
  - `JobRunnerSandbox.new` creates a tmpdir with `git/dehydrated` (fake, executable), `requests/`, `host.json`; `#cleanup` removes it.
  - `#add_request(fqdn:, dn:, csr_pem:, sans: [dn], env: {}, validation_hook: nil, hook: nil) -> String` (returns request_base_dir) appends an entry to `requests.json` with the same keys `manifests/setup/requests.pp` produces, including `dehydrated_config_content` (so `prepare_files` runs).
  - `#csr(key = OpenSSL::PKey::RSA.new(3072), cn: 'test.example.com') -> String` PEM.
  - `#write_existing(dn:, csr_pem:, crt_days_left:, ca_days_left: crt_days_left, config: nil)` writes stored CSR, crt, `_ca.pem` and the `<base>.json` state file into the request dir.
  - `#register_account(valid: true)` writes `registration_info.json`.
  - `#fake_dehydrated(sign_certs: 2, register_exit: 0, sign_exit: 0)` configures the fake: it appends its argv to `calls.log`, on `--signcsr` prints `sign_certs` PEM certificates (generated in Ruby, 90 days validity), exits with the configured codes.
  - `#run(*args, env: {}) -> [stdout, stderr, Process::Status]` runs `files/dehydrated_job_runner.rb *args host.json` via `Open3.capture3` with `env`, using the interpreter from `ENV['JOB_RUNNER_RUBY']`, defaulting to `RbConfig.ruby`. rspec itself runs on the bundle's Ruby; only the runner subprocess uses the agent's Ruby.
  - `#calls -> Array<String>`, `#status -> Hash` (parsed `status.json`), `#monitoring -> String`, `#file(dn, suffix) -> String|nil`.

- [ ] **Step 1: Write the specs.** One `it` per scenario, asserting `calls`, files and `status` exactly:
  - `signs a new request`: no stored files → calls == [`--register` call, `--signcsr` call]; crt and `_ca.pem` written; `<base>.json` written; status `error_message` == `'CRT/CA uptodate'`, `statuscode` == 0; monitoring first line `OK`.
  - `does nothing for an unchanged valid certificate`: stored CSR == new CSR, crt 60 days left → calls == []; crt unchanged.
  - `re-signs when the CSR changed`: stored CSR differs → `--signcsr` called; stored CSR replaced by new content.
  - `re-signs when the certificate expires within 30 days`: crt 10 days left.
  - `re-signs when the CA chain expires within 30 days`: ca 10 days left, crt 60.
  - `re-signs when the SANs changed`: stored `<base>.json` has different `subject_alternative_names`.
  - `reports a failed account registration`: no registration, `register_exit: 1` → status `'Account registration failed'`, statuscode 1, no `--signcsr` call; monitoring `CRITICAL`.
  - `rejects weak CSRs without touching files`: RSA 2048 CSR, stored CSR present → status `'CSR rejected by key policy'`, 255; stored CSR unchanged.
  - `reports a failing domain validation hook`: hook script exiting 3 → `'Domain validation hook failed'`, 3, no `--signcsr`.
  - `reports a missing dehydrated hook`: `hook:` path that does not exist → `'Configured Dehydrated hook does not exist or is not executable'`, 255.
  - `reports missing CA certificates in the dehydrated output`: `sign_certs: 1` → `'CSR signing failed'`, 255.
  - `processes all requests even if one fails`: two requests, first fails → second still signed; monitoring `CRITICAL`, `OK: 1, FAILED: 1`.

- [ ] **Step 2: Run them against the unmodified runner**

Run: `bundle exec rspec spec/unit/files/dehydrated_job_runner_behavior_spec.rb`
Expected: all PASS. If a scenario fails, the spec is wrong about current behavior, so fix the spec, never the runner.

- [ ] **Step 3: Commit** (`Add characterization specs for the job runner`)

### Task 1b: Run the runner specs against the openvox-agent debs

**Files:**
- Create: `.github/workflows/job_runner.yml`

- [ ] **Step 1: Workflow.** `permissions: contents: read`; triggers `pull_request` and `push` to master. Matrix `openvox: [8, 9]` × `os: [debian12, debian13]` (drop combinations without packages), job runs in container `debian:<codename>`:
  1. `apt-get install -y wget ca-certificates git ruby ruby-bundler build-essential` (system Ruby only drives rspec).
  2. Install `https://apt.voxpupuli.org/openvox${openvox}-release-${os}.deb` with `dpkg -i`, then `apt-get update && apt-get install -y openvox-agent`. Check the release package names on apt.voxpupuli.org when writing the workflow.
  3. `bundle install` with `BUNDLE_WITHOUT=development:system_tests:release`.
  4. `JOB_RUNNER_RUBY=/opt/puppetlabs/puppet/bin/ruby bundle exec rspec spec/unit/files`.
  5. Print `/opt/puppetlabs/puppet/bin/ruby -v` so the log shows what was tested.
- [ ] **Step 2: Verify locally** with `podman run` (or docker) of the same steps for openvox 8 on debian12; all runner specs PASS.
- [ ] **Step 3: Commit** (`Test the job runner against the openvox-agent packages`)

### Task 2: Journald-aware logger

**Files:**
- Modify: `files/dehydrated_job_runner.rb` (top of file, replace `debug_log`)
- Test: `spec/unit/files/dehydrated_job_runner_spec.rb`

**Interfaces:**
- Produces:
  - `parse_log_level(value) -> Integer|nil`: `Logger::DEBUG/INFO/WARN/ERROR` for `debug`, `info`, `warn`/`warning`, `error` (case-insensitive), nil otherwise.
  - `build_logger(io = $stdout, level: Logger::INFO, journald: ENV.key?('JOURNAL_STREAM')) -> Logger`
  - `module RunnerLog; def self.logger; def self.logger=(logger); end`; and a top-level `log` helper returning `RunnerLog.logger` (lazily `build_logger`).
  - `configure_logging(argv, env = ENV) -> Logger`: removes `--debug` from `argv`, sets `RunnerLog.logger`; on an invalid `DEHYDRATED_LOG_LEVEL` logs one warning `invalid DEHYDRATED_LOG_LEVEL "<value>", using info`.

- [ ] **Step 1: Write failing tests**: `maps journald priorities` (`<7>`,`<6>`,`<4>`,`<3>` for debug…error), `prefixes every line of a multi-line message` (`"a\nb"` at error → `"<3>a\n<3>b\n"`), `uses a readable format without JOURNAL_STREAM` (matches `/\A\d{4}-\d\d-\d\d \d\d:\d\d:\d\d INFO hello\n\z/`), `filters below the configured level`, `--debug wins over DEHYDRATED_LOG_LEVEL=error`, `falls back to info on invalid level`.
- [ ] **Step 2: Run, expect FAIL** (`undefined method build_logger`).
- [ ] **Step 3: Implement** with `Logger.new(io)` and a custom `formatter` proc; set `io.sync = true` when possible so lines reach the journal immediately. Replace every `debug_log(...)` call with `log.debug(...)` (wording unchanged in this task). Call `configure_logging(ARGV)` in the main block where `$DEBUG_MODE` was set; delete `$DEBUG_MODE` and `debug_log`.
- [ ] **Step 4: Run the full runner specs** (`bundle exec rspec spec/unit/files`): Task 1 specs and the new tests PASS.
- [ ] **Step 5: Commit** (`Job runner: journald-aware leveled logging`)

### Task 3: Log every decision with its reason

**Files:**
- Modify: `files/dehydrated_job_runner.rb` (`handle_request`, `update_csr`, `cert_still_valid?`, `sign_csr`, `run_config`, `with_environment`)
- Test: `spec/unit/files/dehydrated_job_runner_behavior_spec.rb` (new log assertions on `run` stdout, run with `env: { 'DEHYDRATED_LOG_LEVEL' => 'info' }` and without `JOURNAL_STREAM`)

**Interfaces:**
- Consumes: `log`, `JobRunnerSandbox` (Tasks 1, 2).
- Produces:
  - `certificate_state(file, days_valid = 30) -> [Symbol, Time|nil]`, Symbol one of `:missing`, `:unreadable`, `:expiring`, `:valid`. `cert_still_valid?` is removed; callers use `state == :valid` (same truth table: missing/unreadable/expiring → not valid).
  - `changed_config_keys(current, new) -> Array<String>`: keys of `current` whose value differs in `new` (equivalent to the old `!(new >= current)`), sorted.
  - `update_csr` returns `:new`, `:changed` or `nil` (truthy exactly when it returned true before).
  - `renewal_reasons(config_keys:, csr_update:, crt_state:, ca_state:) -> Array<String>`, empty means nothing to do. Exact strings, in this order: `configuration changed: <keys joined by ', '>`, `new CSR` / `CSR changed`, `certificate missing` / `certificate unreadable` / `certificate expires <YYYY-MM-DD> (in <n> days)`, same three with `CA chain` instead of `certificate`.
  - `request_tag(fqdn, dn) -> "[<fqdn>/<dn>]"`, the prefix of every per-request log line.

Log lines (info unless stated; `T` = `request_tag`):
- `T checking request (base filename <base>)` at debug.
- `T registering ACME account` before registration; on failure error `T account registration failed (exit <n>): <first non-empty stderr/stdout line>`.
- `T CSR rejected by key policy: <violation>` at error.
- `T nothing to do, certificate valid until <YYYY-MM-DD>`.
- `T requesting certificate: <reasons joined by ', '>`.
- `T domain validation hook failed (exit <n>): <first line>` at error; `T dehydrated hook <path> does not exist or is not executable` at error.
- `T certificate issued, serial <hex>, valid until <YYYY-MM-DD>`; signing failure at error `T signing failed (exit <n>): <first line>`.
- Full stdout/stderr of hooks and dehydrated: debug only, unchanged content.
- `with_environment` debug line lists variable names only.

- [ ] **Step 1: Add failing log assertions** to the Task 1 scenarios (one `expect(stdout).to include(...)` per line above), plus `logs unreadable certificate` (crt file containing `garbage` → `certificate unreadable`) and `never logs environment values` (env `{'CF_API_TOKEN' => 'SUPERSECRET'}`, run with `--debug` → stdout and stderr do not include `SUPERSECRET`, stdout includes `CF_API_TOKEN`).
- [ ] **Step 2: Run, expect the new assertions to FAIL** and all Task 1 behavior assertions to still PASS.
- [ ] **Step 3: Implement.** Keep the side-effect order of `handle_request` exactly: OCSP cleanup → account registration → config comparison → key policy → `update_csr` → decision → validation hook → hook check → `sign_csr` → write `<base>.json`. Compute `crt_state`/`ca_state` after `update_csr` (as today). Remove the dead `RUBY_VERSION > 2.3` branch via `changed_config_keys`. Return values and status messages stay identical.
- [ ] **Step 4: Run** `bundle exec rspec spec/unit/files`: all PASS.
- [ ] **Step 5: Commit** (`Job runner: log renewal decisions and their reasons`)

### Task 4: Run summary and exception context

**Files:**
- Modify: `files/dehydrated_job_runner.rb` (`run_config`, main block)
- Test: `spec/unit/files/dehydrated_job_runner_behavior_spec.rb`

**Interfaces:**
- Consumes: `log`, `request_tag`, `JobRunnerSandbox`.
- Produces: log lines `starting run: <n> requests from <requests.json path>`; `run finished in <s.s>s: <ok> ok, <failed> failed, <issued> certificates issued` (info when failed == 0, warning otherwise); on exception, error `T unexpected error: <Class>: <message>`, then re-raise.

- [ ] **Step 1: Failing tests**: `logs a run summary` (two requests, one failing → stdout matches `/run finished in \d+\.\ds: 1 ok, 1 failed, 1 certificates issued/`), `logs unexpected exceptions with request context` (request whose `request_base_dir` is a regular file, so `mkdir_p` raises → stdout includes `[<fqdn>/<dn>] unexpected error: Errno::EEXIST`, process exit status non-zero, as before).
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement**: count issued certificates from the `handle_request` result; wrap the per-request block (including `prepare_files`) in `rescue StandardError => e` that logs and re-raises.
- [ ] **Step 4: Run** `bundle exec rspec spec/unit/files`: PASS.
- [ ] **Step 5: Commit** (`Job runner: log run summary and unexpected errors`)

### Task 5: systemd unit, Puppet parameter, docs

**Files:**
- Modify: `manifests/init.pp` (new parameter + `@param` doc), `manifests/setup/dehydrated_host.pp` (`$service_content`), `README.md` (Monitoring & debugging section), `CHANGELOG.md` (3.0.0 section), `REFERENCE.md` (regenerated)
- Test: `spec/classes/setup/dehydrated_host_spec.rb`

**Interfaces:**
- Produces: `dehydrated::job_runner_log_level`, type `Enum['debug', 'info', 'warning', 'error']`, default `'info'`.
- Produces: `dehydrated::job_runner_ruby`, type `Stdlib::Absolutepath`, default `'/opt/puppetlabs/puppet/bin/ruby'`. Today `ExecStart` runs the script directly and its `#!/usr/bin/env ruby` shebang picks whatever `ruby` is in the unit's `PATH`; the unit now names the interpreter explicitly. This is the only intended behavior change and gets its own CHANGELOG bullet.

- [ ] **Step 1: Failing spec**: the `systemd::timer` `dehydrated_host_script.timer` `service_content` contains `SyslogIdentifier=dehydrated-job-runner`, `Environment="DEHYDRATED_LOG_LEVEL=info"` and `ExecStart=/opt/puppetlabs/puppet/bin/ruby <base>/dehydrated_job_runner.rb <base>/config.json`; with `job_runner_log_level => 'debug'` it contains `DEHYDRATED_LOG_LEVEL=debug`; with `job_runner_ruby => '/usr/bin/ruby'` ExecStart starts with `/usr/bin/ruby`.
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement** the parameter and the two unit lines. README: replace "Unfortunately proper logging … not implemented yet" with how to read logs (`journalctl -u dehydrated_host_script.service`, `-p warning` for problems, `SyslogIdentifier`) and the log level parameter. CHANGELOG: one bullet. Regenerate REFERENCE.md.
- [ ] **Step 4: Verify**: `bundle exec rspec --pattern 'spec/{classes,defines,type_aliases,unit,functions}/**/*_spec.rb'` 0 failures; `bundle exec rake validate lint check` exit 0; `bundle exec rubocop` no offenses.
- [ ] **Step 5: Commit** (`Configure job runner logging via systemd unit`)
