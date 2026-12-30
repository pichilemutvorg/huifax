<?php

return [

    /*
    |--------------------------------------------------------------------------
    | Trusted proxies
    |--------------------------------------------------------------------------
    |
    | When HUIFAX runs behind a reverse proxy that terminates HTTPS, the app
    | only learns the original scheme, host and client address from the
    | X-Forwarded-* headers, and it only honors them when the request comes
    | from one of these addresses. Without it the panel builds http:// URLs
    | on an https:// site and uploads fail.
    |
    | Comma-separated IP addresses or CIDR ranges, or `*` to trust any
    | caller (only when the app is not reachable except through the proxy).
    | Leave empty when there is no proxy.
    |
    */

    'proxies' => env('TRUSTED_PROXIES') ?: null,

];
