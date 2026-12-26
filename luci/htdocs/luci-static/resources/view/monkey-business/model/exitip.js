'use strict';
'require baseclass';

function message(result) {
  var reason = result.reason || result.error;
  var messages = {
    resolve_failed: _('Could not resolve the IP lookup service through the current route. Try again later.'),
    connect_failed: _('Could not connect to the IP lookup service through the current route. Try again later.'),
    proxy_failed: _('The local proxy could not complete the IP lookup request. Try again later.'),
    request_timeout: _('The external IP check timed out. Try again later.'),
    tls_failed: _('The secure connection to the IP lookup service failed. Check the router clock and certificates.'),
    transfer_failed: _('The IP lookup response was interrupted. Try again later.'),
    response_too_large: _('The IP lookup service returned an oversized response.'),
    response_write_failed: _('The router could not save the IP lookup response. Check available memory.'),
    write_failed: _('The router could not prepare the external IP check. Check available memory.'),
    dependency_failed: _('The router could not run the external IP check. Check curl and its dependencies.'),
    invalid_json: _('The IP lookup service returned an invalid response.'),
    invalid_ip: _('The IP lookup service did not return a valid IP address.'),
    invalid_response: _('The IP lookup service returned an invalid response.'),
    busy: _('Other checks are running. Try the external IP check again shortly.'),
    live_listener_missing: _('The local IP-check proxy is unavailable. Check whether the VPN is running.'),
    invalid_exit_host: _('The IP lookup service address is invalid.'),
    unsafe_probe_directory: _('The router could not safely prepare the external IP check.'),
    rpc_failed: _('No reply from the router. Refresh its status and try again.'),
  };

  if (reason === 'http_error' && result.http_status === 429)
    return _('The IP lookup service is limiting requests. Try again later.');
  if (reason === 'http_error' && result.http_status >= 500)
    return _('The IP lookup service is temporarily unavailable. Try again later.');
  if (reason === 'http_error') return _('The IP lookup service rejected the request. Try again later.');

  return Object.prototype.hasOwnProperty.call(messages, reason)
    ? messages[reason]
    : _('Could not determine the external IP. Try again later.');
}

function info(result) {
  result = result || {};
  if (!result.error && result.ip)
    return { text: result.ip + (result.code ? ' · ' + result.code : ''), detail: result.country || '', failed: false };
  var details = [];
  var reason = result.reason || result.error;

  if (/^[a-z][a-z0-9_]{0,63}$/.test(reason || '')) details.push(reason);
  if (Number.isInteger(result.curl_code) && result.curl_code >= 0 && result.curl_code <= 255)
    details.push('curl ' + result.curl_code);
  if (Number.isInteger(result.http_status) && result.http_status >= 100 && result.http_status <= 599)
    details.push('HTTP ' + result.http_status);

  return {
    text: message(result),
    detail:
      _('An unsuccessful IP lookup does not by itself mean that the VPN is down.') +
      (details.length ? ' (' + details.join(', ') + ')' : ''),
    failed: true,
  };
}

return baseclass.extend({ info: info });
