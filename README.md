# dehydrated

[![Puppet Forge](http://img.shields.io/puppetforge/v/bzed/dehydrated.svg)](https://forge.puppet.com/bzed/dehydrated)

Centralized CSR signing with Let’s Encrypt™. The keys stay on the host they belong to.


#### Table of Contents

1. [Description](#description)
2. [Setup - The basics of getting started with dehydrated](#setup)
    * [What dehydrated affects](#what-dehydrated-affects)
    * [Setup requirements](#setup-requirements)
    * [Beginning with dehydrated](#beginning-with-dehydrated)
3. [Usage - Configuration options and additional functionality](#usage)
    * [Monitoring and debugging](#monitoring--debugging)
    * [Key policy](#key-policy)
4. [Migrating from bzed-letsencrypt](#migrating-from-bzed-letsencrypt)
5. [Limitations - OS compatibility, Deployment time, etc.](#limitations)
6. [Development - Guide for contributing to the module](#development)

## Description

bzed-dehydrated creates private keys and certificate signing requests (CSRs). It transfers each CSR to a central host, for example your Puppet server. On that host, the well known dehydrated tool signs the CSR: https://github.com/dehydrated-io/dehydrated

The module ships the signed certificates back to the host that made the request.

You must supply a suitable hook script for dehydrated. The default challenge type is DNS-01. If your hook supports it, you can also create the files for an HTTP-01 challenge.

Let’s Encrypt is a trademark of the Internet Security Research Group. All rights reserved.

### Deprecation of bzed-letsencrypt
The release of **bzed-dehydrated** deprecates the old module *bzed-letsencrypt*.

The new name prevents trademark problems. The rename also keeps the API of the old module unchanged for its users. A later release can change bzed-letsencrypt into a wrapper around this module if users ask for it. Because the new module has more features and options, a wrapper is not very useful.

The migration of an existing installation needs some work. See [Migrating from bzed-letsencrypt](#migrating-from-bzed-letsencrypt) for help. The larger flexibility and the fewer workarounds in the code are the reason for the new module.

## Setup

### What dehydrated affects

dehydrated uses Facter to get the signed certificates and other data from your central signing hosts. This applies when a Puppet server is not the host that signs the certificates.

The module transfers only the certificates that need a renewal. It is not known how well this approach scales for a large number of certificates. A Puppet server, designated for this task, is the better option.

### Setup Requirements

Make sure that exported resources work and that pluginsync is enabled.


### Beginning with dehydrated

You need these items:

 -  A host with internet access, preferably a Puppet server. This host is the *dehydrated host*.
 -  A working hook script for dehydrated. See [dehydrated-io/dehydrated](https://github.com/dehydrated-io/dehydrated/tree/master/docs) for examples and documentation.
 -  bzed-dehydrated installed as the `dehydrated` module in your Puppet environment.
    You also need these modules: `puppetlabs-stdlib` (>= 4.25.1), `puppetlabs-concat` (>= 4.1.0), `puppetlabs-vcsrepo` (>= 2.3.0) and `puppet-systemd` (>= 3.0.0).
    You also need `puppetlabs-cron_core` (>= 1.0.0) to remove the legacy cron job.
 -  Puppet 8.x, or openvox 8.x or 9.x. Older versions are not supported.
 -  Working exported resources. Make sure that your PuppetDB works well. This module depends on it.

## Usage

This section describes only the basic usage. See the reference for all settings. Do these steps for a basic setup:

 1.  Do a basic setup of your **dehydrated host**:

        class { 'dehydrated' :
            dehydrated_host => 'your.dehydrated.host.example.com',
        }

 2.  This example uses the Cloudflare® hook for dehydrated. Get [socram8888/dehydrated-hook-cloudflare](https://github.com/socram8888/dehydrated-hook-cloudflare/blob/master/cf-hook.sh) and install it as */opt/dehydrated/hooks/dns-01.sh* **on your dehydrated host**.

 3.  Add the hook configuration to the class from step 1:

        class { 'dehydrated' :
            dehydrated_host => 'your.dehydrated.host.example.com',
            dehydrated_environment => {
                'CF_EMAIL' => 'your@email.address',
                'CF_KEY'   => 'your-long-Cloudflare-api-key',
            }
        }

 4.  On the host that needs a new certificate, add this code to your Puppet code:

        class { 'dehydrated' :
            dehydrated_host => 'your.dehydrated.host.example.com',
            challengetype   => 'dns-01',
        }
        ::dehydrated::certificate { 'my-https-host.example.com' :
            subject_alternative_names => [ 'example.com', 'host2.example.com' ],
        }

 5.  Wait. A systemd timer requests the certificates, not Puppet directly. Otherwise the Puppet runs take much too long. A few Puppet runs are necessary before the certificate appears on the target host. See [Deployment workflow](#deployment-workflow) for a detailed description.

### Using hiera
To use Hiera, make sure that you include the `dehydrated` class somewhere. Set the defaults for all hosts as follows. This example configures dehydrated in a way that is compatible with the old bzed-letsencrypt setup:

    dehydrated::dehydrated_host: 'my.dehydrated.host'
    dehydrated::base_dir: '/etc/letsencrypt'
    dehydrated::group: 'letsencrypt'
    dehydrated::letsencrypt_ca: 'v2-production'
    dehydrated::challengetype: 'dns-01'
    dehydrated::dehydrated_hook: 'tophosting_hook.py'
    dehydrated::dehydrated_domain_validation_hook: 'domain_validation_hook.sh'

And to request certificates:

    dehydrated::certificates:
        - "*.subdomain.example.com"
        - "subdomain.example.com"
        - - "san.example.com"
          - [ "second_domain.san.example.com", "third_domain.san.example.com" ]

With the YAML snippet above, you request these certificates:
 -  A wildcard certificate for __*.subdomain.example.com__
 -  A normal certificate for __subdomain.example.com__
 -  A SAN certificate for __san.example.com__, with **second_domain.san.example.com**
    and **third_domain.san.example.com** as subject alternative names.

### Service Notification (Restart/Reload)
When the module creates or renews a certificate, you usually must restart or reload the service that uses it, for example Nginx, Apache or HAProxy.

Subscribe the service to `Dehydrated::Certificate::Deploy[$dn]`. The module declares this resource for every certificate, also before the first certificate arrives. The resource sends refresh events only when the deployed certificate, key, chain or pfx files change.

```puppet
service { 'haproxy':
    ensure    => running,
    enable    => true,
    subscribe => Dehydrated::Certificate::Deploy['my-https-host.example.com'],
}
```

A subscription to `Dehydrated::Certificate[$dn]`, or `notify` on it, still works. But it also sends refresh events when only the CSR or a staged key changes, for example after a change to the subject alternative names. Your service then reloads although no new certificate is available. The deployed files are consistent in that case, so the reload is harmless, but it is not necessary.

### Monitoring & debugging
 -  The output and the errors of the last systemd timer run are in **/opt/dehydrated/status.json**.
 -  The job runner writes its log to the journal. Read a run with

        journalctl -u dehydrated_host_script.service

    Every line of the job runner has `SyslogIdentifier=dehydrated-job-runner`. Filter the lines with `journalctl -t dehydrated-job-runner`. Use `-p warning` to see only the problems:

        journalctl -u dehydrated_host_script.service -p warning

    The timer `dehydrated_host_script.timer` starts the unit `dehydrated_host_script.service` four times per hour, at the minutes 03, 18, 33 and 48.

    The job runner logs the renewal decision for every requested certificate, for example:

        [foo.example.com/foo.example.com] requesting certificate: CSR changed
        [bar.example.com/bar.example.com] nothing to do, certificate valid until 2027-03-08

    Every run ends with a summary line. The job runner logs this line as a warning if a request failed:

        run finished in 3.0s: 2 ok, 0 failed, 1 certificates issued

    The job runner logs errors with the error priority. The log level defaults to `info`. The `job_runner_log_level` parameter (`debug`, `info`, `warning`, `error`) sets the level for the systemd unit. At `debug`, the job runner also logs the commands that it runs, and the output of dehydrated and of the domain validation hook:

        class { 'dehydrated' :
          dehydrated_host      => 'dehydrated.example.com',
          job_runner_log_level => 'debug',
        }

    **Warning:** At `debug`, the journal contains the full output of the domain validation hook and of dehydrated. Make sure that your hooks do not print credentials from `dehydrated_environment`.

    Members of the `systemd-journal` group can read the journal.

    The unit runs the job runner with the Ruby of the agent installation: `/opt/puppetlabs/puppet/bin/ruby` for a puppetlabs/openvox installation, `/usr/bin/ruby` otherwise. Set `job_runner_ruby` to use a different interpreter.
 -  You can monitor the timer results with check\_statusfile. Debian and its derivatives have this tool in the _nagios-plugins-contrib_ package. The source code is here: [check_statusfile](https://github.com/bzed/pkg-nagios-plugins-contrib/blob/master/dsa/checks/dsa-check-statusfile)

    The first line of the status file is `OK` or `CRITICAL`. The file also contains the summary and the errors:

        # /usr/lib/nagios/plugins/check_statusfile /opt/dehydrated/monitoring.status
        dehydrated certificates: OK: 2, FAILED: 1
        foo.example.com (from bar.example.com): some error description


### Key policy

The module supports two key types:

* RSA keys with at least 3072 bits. The default is 3072 bits.
* ECDSA keys on `secp384r1` (P-384).

The module refuses ECDSA P-256 (`prime256v1`) keys and RSA keys below 3072 bits. This policy follows Chrome's [announced move away from ECDSA P-256](https://blog.google/security/keeping-https-connections-safe-in-chrome/) as part of its post-quantum migration.

* A configuration with `algorithm => 'prime256v1'`, or with a `key_size` below 3072, fails catalog compilation.
* The module rotates the existing keys on agents that violate the policy and logs a warning. A weak EC key always becomes a `secp384r1` key, never an RSA key, also with the default `rsa` algorithm. A weak RSA key uses the configured `algorithm` and `key_size`.
* The rotation has stages. The module writes the new key to `<key>.next` and creates the CSR from it. The services continue to use the current key and certificate. The module waits for the certificate for the new key. Then it replaces the key, the certificate, the chain and the pfx files in the same Puppet run.
* The dehydrated host refuses to sign a CSR with such a key. The request shows as failed in the monitoring status file.

## Migrating from _bzed-letsencrypt_
If you used the bzed-letsencrypt module before, use these settings on the hosts that request certificates:

    class { 'dehydrated' :
        group    => 'letsencrypt',
        base_dir => '/etc/letsencrypt',
    }

The migration of the files on the dehydrated host, the former letsencrypt host, is more difficult and not implemented. Use a new setup or a manual migration.

## Reference

An HTML version of the reference is available here: https://bzed.github.io/bzed-dehydrated/
There is also a Markdown version in REFERENCE.md

## Monitoring

The timer-triggered dehydrated worker writes a status file in the format of check\_statusfile. Debian and its derivatives have this tool in the _nagios-plugins-contrib_ package. If you do not use Debian, get the source code here: [check_statusfile](https://github.com/bzed/pkg-nagios-plugins-contrib/blob/master/dsa/checks/dsa-check-statusfile)

## Limitations

Let’s Encrypt limits apply. This code can also fail for your use case. Test the module against the Let’s Encrypt testing CA. A test against the production CA can use up the limit for failed authorizations.

### Deployment workflow

The certificates need some time to appear on the target host. This delay is a result of the way this module works. The steps below create all certificate files. The time depends on your Puppet and systemd timer schedule.

|Step|Server|System|Description|Relevant Source|
|----|:-----|:-----|:----------|:--------------|
|1|target|puppet|Create the key and the CSR|[dehydrated::certificate](manifests/certificate.pp) [dehydrated::certificate::csr](manifests/certificate/csr.pp)|
|2|target|puppet|Get the CSR from `$facts['dehydrated_domains']` and export it as a `dehydrated::certificate::request`.|[dehydrated](manifests/init.pp)|
|3|*dehydrated host*|puppet|Collect all `dehydrated::certificate::request` resources and save them for the systemd timer.|[dehydrated](manifests/init.pp) [dehydrated::certificate::request](manifests/certificate/request.pp) |
|4|*dehydrated host*|systemd|Find the files from the previous step and request the certificates.|[dehydrated_job_runner](files/dehydrated_job_runner.rb)|
|5|*dehydrated host*|puppet|Find the certificates and export them as `dehydrated::certificate::transfer`|[dehydrated](manifests/init.pp) [dehydrated::certificate::collect](manifests/certificate/collect.pp)|
|6|target|puppet|Collect all `dehydrated::certificate::transfer` resources and save them to the files.|[dehydrated](manifests/init.pp) [dehydrated::certificate::transfer](manifests/certificate/transfer.pp)|
|7|target|puppet|Deploy the certificate and the CA. The module creates the joined files such as `*_fullchain.pem` and builds the PFX file.|[dehydrated::certificate](manifests/certificate.pp) [dehydrated::certificate::deploy](manifests/certificate/deploy.pp)|

### PFX on Windows < Server 2019 / Windows 10 1809
To use PKCS#12/PFX files on these Windows releases, set `-keypbe` and `-certpbe` to `PBE-SHA1-3DES` and `-macalg` to `sha1`.

Set these parameters as follows:

    dehydrated::pkcs12_certpbe: 'PBE-SHA1-3DES'
    dehydrated::pkcs12_keypbe: 'PBE-SHA1-3DES'
    dehydrated::pkcs12_mac_algorithm: 'sha1'

#### Additional information

Ruby 3.3.0 and newer can set the MAC algorithm with its OpenSSL library. If you use `pkcs12_mac_algorithm` with an older Ruby, the module uses the `openssl` command line tool to create the PFX file with the specified options.

## Development

Use the GitHub issue tracker and send pull requests. Make sure that these commands pass for your pull request:

    bundle exec rake validate lint check rubocop
    bundle exec rake spec

If you change a documentation comment in `manifests/`, `types/` or `lib/`, update REFERENCE.md and commit it with your change:

    bundle exec rake strings:generate:reference

**Note:** CI fails if REFERENCE.md does not match the code. CI builds and publishes the [GitHub Pages documentation](https://bzed.github.io/bzed-dehydrated/) for each change on `master`.

### Support and help
This Puppet module has no commercial support. Open a bug in the issue tracker if you need help. Add enough information about your setup and about the steps that you did so far.

You can also send an [email](mailto:bernd@bzed.de). Use GPG to encrypt confidential data:

    ECA1 E3F2 8E11 2432 D485  DD95 EB36 171A 6FF9 435F

There is also an [Amazon wishlist](https://www.amazon.de/registry/wishlist/1TXINPFZU79GL).
