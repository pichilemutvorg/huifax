<?php

namespace Tests\Feature;

use Illuminate\Support\Facades\Route;
use Tests\TestCase;

class TrustedProxiesTest extends TestCase
{
    protected function setUp(): void
    {
        parent::setUp();

        Route::get('/_scheme', fn () => [
            'secure' => request()->isSecure(),
            'url' => url('/admin'),
            'ip' => request()->ip(),
        ]);
    }

    public function test_forwarded_headers_from_a_trusted_proxy_are_honored(): void
    {
        config(['trustedproxy.proxies' => '10.0.0.5, 192.168.0.0/16']);

        $this->forwardedRequest(from: '10.0.0.5')
            ->assertExactJson([
                'secure' => true,
                'url' => 'https://huifax.example.org/admin',
                'ip' => '203.0.113.9',
            ]);
    }

    public function test_forwarded_headers_from_an_untrusted_address_are_ignored(): void
    {
        config(['trustedproxy.proxies' => '10.0.0.5']);

        $this->forwardedRequest(from: '10.0.0.66')
            ->assertJson(['secure' => false, 'ip' => '10.0.0.66']);
    }

    public function test_forwarded_headers_are_ignored_without_trusted_proxies(): void
    {
        config(['trustedproxy.proxies' => null]);

        $this->forwardedRequest(from: '10.0.0.5')
            ->assertJson(['secure' => false, 'ip' => '10.0.0.5']);
    }

    private function forwardedRequest(string $from)
    {
        return $this->withServerVariables(['REMOTE_ADDR' => $from])
            ->withHeaders([
                'X-Forwarded-Proto' => 'https',
                'X-Forwarded-Host' => 'huifax.example.org',
                'X-Forwarded-Port' => '443',
                'X-Forwarded-For' => '203.0.113.9',
            ])
            ->get('/_scheme');
    }
}
