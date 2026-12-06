# Base class for the certificate handling with dehydrated.
#
# The class sets the default values and includes the setup classes. Use
# `dehydrated::certificate` to request a certificate.
#
# @summary Base class that sets the default values and includes the setup classes.
#
# @example
#   # This is sufficient in most cases.
#   include dehydrated
#
#   # To upgrade from bzed-letsencrypt, use these options to stay
#   # compatible with the old group and directory:
#   class { 'dehydrated' :
#     group    => 'letsencrypt',
#     base_dir => '/etc/letsencrypt',
#   }
#
# @api public
#
# @param base_dir
#   Directory where the module stores the keys, the CSRs and the certificates.
#   Defaults to `/etc/dehydrated` on Debian, to `/etc/pki/dehydrated` on other
#   Linux and Unix systems, and to `C:/LE_certs` on Windows.
# @param crt_dir
#   Directory where the module stores the certificates.
#   Defaults to `${base_dir}/certs`.
# @param csr_dir
#   Directory where the module stores the CSRs.
#   Defaults to `${base_dir}/csr`.
# @param key_dir
#   Directory where the module stores the private keys.
#   Defaults to `${base_dir}/private`.
# @param user
#   The owner of the files in `base_dir`.
#   On Linux it defaults to the user that runs the Puppet agent.
#   On Windows you must set it.
# @param group
#   The group that owns the files in `base_dir`.
#   On Linux it defaults to `dehydrated` when the agent runs as root, and to the
#   Puppet group otherwise. Add a non-root process to this group to give it
#   access to the private keys.
#   On Windows you must set it.
# @param dehydrated_user
#   The user that runs the dehydrated script.
#   Only used on the dehydrated host.
#   Defaults to `dehydrated` when the agent runs as root, and to the agent user
#   otherwise.
# @param dehydrated_group
#   The group that runs the dehydrated script.
#   Only used on the dehydrated host.
#   Defaults to the value of `group`.
# @param letsencrypt_ca
#   The Let's Encrypt CA to use. Defaults to `v2-production`.
#   Set `letsencrypt_cas` to add your own ACME compatible CA.
#   Use `dehydrated::certificate` to set a different CA for one certificate.
# @param letsencrypt_cas
#   Hash with the definitions of the ACME compatible CAs that this module
#   supports. It contains the URL and the hash of the `v2-production` and the
#   `v2-staging` Let's Encrypt CA. Add your own CA here.
# @param dh_param_size
#   Size of the DH params in bits. Must be 2048 or more. Defaults to 2048.
# @param challengetype
#   Default challenge type. Supported: `http-01`, `dns-01` and `tls-alpn-01`.
#   Defaults to `dns-01`.
#   Use `dehydrated::certificate` to set a different type for one certificate.
# @param algorithm
#   Default key algorithm or elliptic curve. Supported: `rsa` and `secp384r1`.
#   `prime256v1` (ECDSA P-256) is not supported.
#   Defaults to `rsa`.
#   Use `dehydrated::certificate` to set a different algorithm for one
#   certificate.
# @param key_size
#   Size of a new RSA key in bits. Only used if `algorithm` is `rsa`.
#   Must be 3072 or more. Defaults to 3072.
#   Use `dehydrated::certificate` to set a different size for one certificate.
# @param dehydrated_base_dir
#   Only used on the dehydrated host.
#   Path where the module stores the dehydrated script and the configuration.
#   Defaults to `/opt/dehydrated`.
# @param dehydrated_git_dir
#   Only used on the dehydrated host.
#   Path where git checks out the dehydrated script.
#   Defaults to `${dehydrated_base_dir}/dehydrated`.
# @param dehydrated_git_tag
#   Only used on the dehydrated host.
#   Version of the dehydrated script to use. Defaults to `v0.7.2`.
#   Change it at your own risk.
# @param dehydrated_git_url
#   Only used on the dehydrated host.
#   Git URL to clone dehydrated from.
#   Defaults to `https://github.com/dehydrated-io/dehydrated.git`.
#   Set it to use an internal mirror.
# @param dehydrated_host
#   The host that requests the certificates. Set it on that host.
#   On all other hosts it is the default for `dehydrated::certificate`.
#   You can set a different host for each certificate.
#   When `$trusted['certname']` matches this value, the class installs dehydrated
#   and sets up the timer that requests the certificates.
# @param dehydrated_requests_dir
#   Only used on the dehydrated host.
#   Directory where the module stores the requests to handle.
#   Defaults to `${dehydrated_base_dir}/requests`.
# @param dehydrated_hooks_dir
#   Only used on the dehydrated host.
#   Directory where the hook scripts must live.
#   Defaults to `${dehydrated_base_dir}/hooks`.
# @param dehydrated_requests_config
#   Only used on the dehydrated host.
#   JSON file with the merged configuration of all requests.
#   Defaults to `${dehydrated_base_dir}/requests.json`.
# @param dehydrated_wellknown_dir
#   Only used on the dehydrated host.
#   Directory that serves the tokens of the `http-01` challenge.
#   Defaults to `${dehydrated_base_dir}/acme-challenges`.
# @param dehydrated_alpncert_dir
#   Only used on the dehydrated host.
#   Directory for the certificates of the `tls-alpn-01` challenge.
#   Defaults to `${dehydrated_base_dir}/alpn-certs`.
# @param dehydrated_host_packages
#   Only used on the dehydrated host.
#   Packages to install on the dehydrated host. Defaults to `['jq']`.
# @param dehydrated_environment
#   Only used on the dehydrated host.
#   Hash of environment variables for dehydrated, for the hook and for the domain
#   validation hook. Empty by default.
# @param job_runner_log_level
#   Only used on the dehydrated host.
#   Log level of the dehydrated job runner. The systemd unit passes it in
#   `DEHYDRATED_LOG_LEVEL`.
#   Supported: `debug`, `info`, `warning` and `error`. Defaults to `info`.
# @param job_runner_ruby
#   Only used on the dehydrated host.
#   Ruby interpreter for the dehydrated job runner.
#   Defaults to `/opt/puppetlabs/puppet/bin/ruby` when the agent runs from a
#   puppetlabs/openvox installation, and to `/usr/bin/ruby` otherwise.
# @param dehydrated_domain_validation_hook
#   Only used on the dehydrated host.
#   Name of the hook script that runs before dehydrated starts.
#   The script must live in `dehydrated_hooks_dir`.
#   Use it to check that you are allowed to request a certificate for a domain.
#   Defaults to undef, which runs no validation hook.
# @param dehydrated_hook
#   Name of the hook script that dehydrated uses to validate the authorization
#   request. The script must live in `dehydrated_hooks_dir` on the dehydrated
#   host. Defaults to `${challengetype}.sh`.
# @param accounts_per_agent
#   Create one ACME account for each Puppet client (`true`, the default), or one
#   account for all clients.
# @param dehydrated_status_file
#   Only used on the dehydrated host.
#   File where the job runner writes its status as pretty printed JSON.
#   Defaults to `${dehydrated_base_dir}/status.json`.
# @param dehydrated_monitoring_status_file
#   Only used on the dehydrated host.
#   Status file for monitoring with check_statusfile. It contains `OK` or
#   `CRITICAL` and a summary of the results.
#   Defaults to `${dehydrated_base_dir}/monitoring.status`.
#   See README.md for details.
# @param manage_user
#   Create `dehydrated_user`/`dehydrated_group` and `user`/`group` when
#   necessary. Defaults to `true` when the agent runs as root on Linux, and to
#   `false` otherwise.
# @param manage_packages
#   Install the packages in `packages` and in `pki_packages`.
#   Defaults to `true` on Linux and to `false` on Windows.
#   It is safe to keep it enabled.
# @param pki_packages
#   Packages to install to create `/etc/pki`. Defaults to an empty array, so no
#   package is installed.
# @param packages
#   Packages to install for this module.
#   Defaults to `['git', 'openssl']` on Linux and to an empty array on Windows.
#   Add more packages when you need them.
# @param certificates
#   Requests certificates without `dehydrated::certificate`.
#   The type is
#       Array[Variant[Dehydrated::DN, Tuple[Dehydrated::DN, Array[Dehydrated::DN]]]]
#   Each entry is a distinguished name or a tuple of a distinguished name and an
#   array of subject alternative names.
#   A single name requests a default certificate.
#   A tuple requests a SAN certificate.
# @param build_pfx_files
#   Create a PKCS12 container with the key, the certificate and the CA
#   certificates.
#   Defaults to `true` on Windows and to `false` on all other systems.
# @param preferred_chain
#   Preferred CA chain of the certificate.
#   The module writes it as `PREFERRED_CHAIN` into the dehydrated configuration.
#   Defaults to undef, which sets no preferred chain.
# @param pkcs12_mac_algorithm
#   The MAC algorithm for PKCS12 files, for example `sha1` or `sha256`.
#   Defaults to `undef`, which uses the OpenSSL default.
#   Set `sha1` if you need compatibility with older systems.
# @param pkcs12_certpbe
#   The certificate encryption algorithm for PKCS12 files, for example
#   `AES-256-CBC`. Defaults to `undef`, which uses the OpenSSL default.
# @param pkcs12_keypbe
#   The private key encryption algorithm for PKCS12 files, for example
#   `AES-256-CBC`. Defaults to `undef`, which uses the OpenSSL default.
#
class dehydrated (
  Stdlib::Absolutepath $base_dir = $dehydrated::params::base_dir,
  Stdlib::Absolutepath $crt_dir = join([$base_dir, 'certs'], $dehydrated::params::path_seperator),
  Stdlib::Absolutepath $csr_dir = join([$base_dir, 'csr'], $dehydrated::params::path_seperator),
  Stdlib::Absolutepath $key_dir = join([$base_dir, 'private'], $dehydrated::params::path_seperator),
  String $user = $dehydrated::params::user,
  String $group = $dehydrated::params::group,
  Optional[String] $dehydrated_user = $dehydrated::params::dehydrated_user,
  Optional[String] $dehydrated_group = $dehydrated::params::dehydrated_group,

  String $letsencrypt_ca = $dehydrated::params::letsencrypt_ca,
  Hash $letsencrypt_cas = $dehydrated::params::letsencrypt_cas,
  Integer[2048] $dh_param_size = $dehydrated::params::dh_param_size,
  Dehydrated::Challengetype $challengetype = $dehydrated::params::challengetype,
  Dehydrated::Algorithm $algorithm = $dehydrated::params::algorithm,
  Integer[3072] $key_size = $dehydrated::params::key_size,

  Stdlib::Absolutepath $dehydrated_base_dir = $dehydrated::params::dehydrated_base_dir,
  Stdlib::Absolutepath $dehydrated_git_dir = "${dehydrated_base_dir}/dehydrated",
  String $dehydrated_git_tag = $dehydrated::params::dehydrated_git_tag,
  Dehydrated::GitUrl $dehydrated_git_url = $dehydrated::params::dehydrated_git_url,
  Stdlib::Fqdn $dehydrated_host = $dehydrated::params::dehydrated_host,
  Stdlib::Absolutepath $dehydrated_requests_dir = "${dehydrated_base_dir}/requests",
  Stdlib::Absolutepath $dehydrated_hooks_dir = "${dehydrated_base_dir}/hooks",
  Stdlib::Absolutepath $dehydrated_requests_config = "${dehydrated_base_dir}/requests.json",
  Stdlib::Absolutepath $dehydrated_wellknown_dir = "${dehydrated_base_dir}/acme-challenges",
  Stdlib::Absolutepath $dehydrated_alpncert_dir = "${dehydrated_base_dir}/alpn-certs",
  Stdlib::Absolutepath $dehydrated_status_file = "${dehydrated_base_dir}/status.json",
  Stdlib::Absolutepath $dehydrated_monitoring_status_file = "${dehydrated_base_dir}/monitoring.status",
  Array $dehydrated_host_packages = $dehydrated::params::dehydrated_host_packages,
  Hash $dehydrated_environment = $dehydrated::params::dehydrated_environment,
  Enum['debug', 'info', 'warning', 'error'] $job_runner_log_level = 'info',
  Stdlib::Absolutepath $job_runner_ruby = $dehydrated::params::job_runner_ruby,
  Optional[Dehydrated::Hook] $dehydrated_domain_validation_hook = $dehydrated::params::dehydrated_domain_validation_hook,
  Dehydrated::Hook $dehydrated_hook = "${challengetype}.sh",
  Boolean $accounts_per_agent = true,

  Boolean $manage_user = $dehydrated::params::manage_user,
  Boolean $manage_packages = $dehydrated::params::manage_packages,

  Array $pki_packages = $dehydrated::params::pki_packages,
  Array $packages = $dehydrated::params::packages,
  Array[Variant[Dehydrated::DN, Tuple[Dehydrated::DN, Array[Dehydrated::DN]]]] $certificates = [],

  Boolean $build_pfx_files = $dehydrated::params::build_pfx_files,
  Optional[String] $pkcs12_mac_algorithm = undef,
  Optional[String] $pkcs12_certpbe = undef,
  Optional[String] $pkcs12_keypbe = undef,
  Optional[String] $preferred_chain = $dehydrated::params::preferred_chain,
) inherits dehydrated::params {
  require dehydrated::setup

  $certificates.each | $certificate | {
    if ($certificate =~ Tuple[Dehydrated::DN, Array[Dehydrated::DN]]) {
      dehydrated::certificate { $certificate[0] :
        subject_alternative_names => $certificate[1],
      }
    } else {
      dehydrated::certificate { $certificate : }
    }
  }

  $dehydrated_domains = $facts['dehydrated_domains']
  if $dehydrated_domains =~ Hash {
    $merge_info = $dehydrated_domains.reduce({ 'ready' => [], 'files' => {} }) |$memo, $entry| {
      $_dn = $entry[0]
      $_config = $entry[1]
      $_base_filename = $_config['base_filename']
      $_dh_param_size = $_config['dh_param_size']
      $_csr = $_config['csr']
      $_crt_serial = $_config['crt_serial']
      $_subject_alternative_names = $_config['subject_alternative_names']
      $_dehydrated_host = $_config['dehydrated_host']

      @dehydrated::certificate::dh { $_base_filename :
        dn            => $_dn,
        dh_param_size => $_dh_param_size,
      }

      $request_name = join(
        concat([$trusted['certname'], $_dn],
          $_subject_alternative_names
        ),
      '-')

      $_request_config = $_config
      if $_csr =~ Dehydrated::CSR {
        @@dehydrated::certificate::request { $request_name :
          request_fqdn    => $trusted['certname'],
          config          => $_request_config,
          dn              => $_dn,
          dehydrated_host => $_dehydrated_host,
        }
      }

      $transfer_query = @("EOF":json)
        ["from", "resources",
          [ "extract",
            [
              "title",
              "certname",
              "parameters.file_type",
              "parameters.request_dn",
              "parameters.file_content"
            ],
            [
              "and",
              [ "=", "certname", "${_dehydrated_host}"],
              [ "=", "type", "Dehydrated::Certificate::Transfer" ],
              [ "=", "parameters.request_fqdn", "${trusted['certname']}" ],
              [ "=", "parameters.request_base_filename", "${_base_filename}" ],
              [ "=", "exported", true ]
            ]
          ]
        ]
        | EOF

      $transfer_data = puppetdb_query($transfer_query)
      $new_files = $transfer_data.reduce($memo['files']) |$files_memo, $transfer| {
        $content = $transfer['parameters.file_content']
        $filenames = {
          'ca'   => "${crt_dir}/${_base_filename}_ca.pem",
          'crt'  => "${crt_dir}/${_base_filename}.crt",
        }
        $filename = $filenames[$transfer['parameters.file_type']]
        $files_memo + {
          $filename => {
            'content' => $content,
            'owner'   => $user,
            'group'   => $group,
          }
        }
      }

      $is_ready = length($transfer_data) == 2
      $new_ready = $is_ready ? {
        true  => $memo['ready'] + [$_dn],
        false => $memo['ready'],
      }

      $result = {
        'ready' => $new_ready,
        'files' => $new_files,
      }
      $result
    }

    $ready_for_merge = $merge_info['ready']
    $transfer_files  = $merge_info['files']
  } else {
    $ready_for_merge = []
    $transfer_files  = {}
  }

  if ($dehydrated_host == $trusted['certname']) {
    require dehydrated::setup::dehydrated_host
    include dehydrated::setup::requests
    Class['dehydrated::setup::dehydrated_host'] -> Class['dehydrated::setup::requests']

    if 'dehydrated_certificates' in $facts {
      $dehydrated_certificates = $facts['dehydrated_certificates']
      $dehydrated_certificates.each |Stdlib::Fqdn $_request_fqdn, Hash $_certificate_configs| {
        $_certificate_configs.each |Dehydrated::DN $_request_dn, $_request_config| {
          $_request_base_dir = $_request_config['request_base_dir']
          $_request_base_filename = $_request_config['base_filename']
          dehydrated::certificate::collect { "${_request_fqdn}-${_request_dn}" :
            request_dn            => $_request_dn,
            request_fqdn          => $_request_fqdn,
            request_base_dir      => $_request_base_dir,
            request_base_filename => $_request_base_filename,
          }
        }
      }
    }
  }
}
