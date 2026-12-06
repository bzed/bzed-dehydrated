# Base class to setup the letsencrypt certificate handling
# with dehydrated.
#
# @summary Base class to define necessary variables and include setup classes.
#
# @example
#   # should be sufficient in most cases.
#   include dehydrated
#
#   # if you are "upgrading" from bzed-letsencrypt,
#   # you might want to use these options to stay
#   # compatible with the old group/directory:
#   class { 'dehydrated' :
#     group    => 'letsencrypt',
#     base_dir => '/etc/letsencrypt',
#   }
#
# @api public
#
# @param base_dir
#   The base directory where keys/csr/certs are stored.
#   Defaults to:
#   - on $::os['family']=='Debian': /etc/dehydrated
#   - on other Linux/Unix systems: /etc/pki/dehydrated
#   - on windows: C:\LE_certs.
# @param crt_dir
#   The directory where certificates are stored. Defaults to ${base_dir}/certs
# @param csr_dir
#   The directory where CSRs are stored. Defaults to ${base_dir}/csr
# @param key_dir
#   The directory where pricate keys are stored. Defaults to ${base_dir}/private
# @param user
#   Linux: The user who owns the files in /etc/dehydrated.
#   Windows: The user who owns the files in C:\LE_Certs. Needs to be specified!
# @param group
#   Linux: The group which owns the files in /etc/dehydrated.
#     If you have a non-root process which needs to access private keys, add its user to this group.
#   Windows: The group which owns the files in C:\LE_Certs. Needs to be specified!
# @param dehydrated_user
#   User to run the dehydrated script as. Only used on the host that actually requests certificates.
# @param dehydrated_group
#   Group to run the dehydrated script as. Only used on the host that actually requests certificates.
# @param letsencrypt_ca
#   Let’s Encrypt CA to use. Defaults to v2-production. See the letsencrypt_cas parameter for a way
#   to specify your own Let’s Encrypt / ACME compatible CA. This configures the default CA to use, but
#   You can actually define different CAs for each certificate, see the dehydrated::certificate
#   define for details.
# @param letsencrypt_cas
#   Hash with the definitions of the official testing and production Let’s Encrypt CAs this
#   puppet module was tested against.
# @param dh_param_size
#   Default size of the DH params we should generate. Defaults to 2048,
#   must be >= 2048.
# @param challengetype
#   Default challengetype to use. Defaults to 'dns-01'. You can specify a different
#   challengetype for each certificate, see dehydrated::certificate.
# @param algorithm
#   Default algorithm / elliptic-curve you want to use. Supported: rsa, secp384r1.
#   prime256v1 (ECDSA P-256) is not supported anymore.
#   Defaults to rsa. You can specify a different algorithm for each certificate,
#   see dehydrated::certificate.
# @param key_size
#   Size of the key if we create a new one.  Only used if algorithm is 'rsa'.
#   Must be >= 3072, defaults to 3072.
#   You can specify a different size for each certificate; see dehydrated::certificate.
# @param dehydrated_base_dir
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host. Path where the dehydrated
#   script and configurations/csrs are being stored. Defaults to '/opt/dehydrated'.
# @param dehydrated_git_dir
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
#   Path where the dehydrated script is being checkout out into using git.
#   Defaults to ${dehydrated_base_dir}/dehydrated.
# @param dehydrated_git_tag
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
#   Version of the dehydrated script we want to use.
#   Change it on your own risk.
# @param dehydrated_git_url
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
#   Git url to clone dehydrated from. If you have an internal mirror/version, you can override
#   the default github url here.
# @param dehydrated_host
#   Default setting for the host you want to request the certificates on.
#   Required on that host, on all others it is used as default for certificates requested
#   via dehydrated::certificate. You can specify a different dehydrated_host on each
#   certificate if you want to.
#   If $trusted['certname'] == $dehydrated::dehydrated_host, dehydrated will be installed
#   and the certificate request cronjob will be setup.
# @param dehydrated_requests_dir
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
#   Path where requests that need to be handled are being stored.
# @param dehydrated_hooks_dir
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
# @param dehydrated_requests_config
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
# @param dehydrated_wellknown_dir
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
# @param dehydrated_alpncert_dir
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
# @param dehydrated_host_packages
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
# @param dehydrated_environment
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
# @param job_runner_log_level
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
#   Log level of the dehydrated job runner, passed to it in DEHYDRATED_LOG_LEVEL.
#   Supported: debug, info, warning, error. Defaults to 'info'.
# @param job_runner_ruby
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
#   Ruby interpreter used to run the dehydrated job runner. Defaults to
#   '/opt/puppetlabs/puppet/bin/ruby' when the agent runs from a
#   puppetlabs/openvox installation, '/usr/bin/ruby' otherwise.
# @param dehydrated_domain_validation_hook
#   Only used if $trusted['certname'] == $dehydrated::dehydrated_host.
# @param dehydrated_hook
#   Name of the hook script dehydrated will use to validate the authorization request. The hook script
#   must live in the $dehydrated_hooks_dir on $dehydrated::dehydrated_host.
# @param accounts_per_agent
#   Create one ACME account per puppet client (true; the default), or one account globally.
# @param dehydrated_status_file
#   File the dehydrated job runner will dump its status into. Pretty printed JSON.
# @param dehydrated_monitoring_status_file
#   Status file for monitoring with check_statusfile, see README.md for details.
# @param manage_user
#   Create $dehydrated_user/$dehydrated_group and $user/$group if necessary.
# @param manage_packages
#   Install required packages using ensure_packages?
#   Should be safe to leave enabled in most cases.
# @param pki_packages
#   Required packages to create /etc/pki. Not really used yet.
# @param packages
#   The list of packages we actually need to install to make this module work properly.
#   You are free to modify this list if you need to.
# @param certificates
#   Allows to request certificates instead of using dehydrated::certificate.
#   The puppet definition of this rather complex parameter is
#       Array[Variant[Dehydrated::DN, Tuple[Dehydrated::DN, Array[Dehydrated::DN]]]]
#   So basically, you need to specify an Array. Contents are either a
#   - distinguished name
#   - tuple with [distinguished name, array of distinguished names]
#   The first case requests a default certificate. The tuple version will request a
#   SAN certificate.
# @param build_pfx_files
#   Create PKCS12 container with key, certificate and ca certificates.
#   Defaults to true on windows, to false on all other OS.
# @param preferred_chain
#   Preferred dehydrated CA chain to use
# @param pkcs12_mac_algorithm
#   The MAC algorithm to use for PKCS12 files, e.g. `sha1`, `sha256`.
#   Defaults to `undef`, which uses the OpenSSL default.
#   Specifying `sha1` can be necessary for compatibility with older systems.
# @param pkcs12_certpbe
#   The certificate encryption algorithm for PKCS12 files, e.g. `AES-256-CBC`.
#   Defaults to `undef`, which uses the OpenSSL default.
# @param pkcs12_keypbe
#   The private key encryption algorithm for PKCS12 files, e.g. `AES-256-CBC`.
#   Defaults to `undef`, which uses the OpenSSL default.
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
