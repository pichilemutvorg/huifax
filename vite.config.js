import { defineConfig } from 'vite';
import laravel from 'laravel-vite-plugin';
import tailwindcss from '@tailwindcss/vite';
import vue from '@vitejs/plugin-vue';

export default defineConfig({
    plugins: [
        laravel({
            input: ['resources/css/display.css', 'resources/js/display/main.js', 'resources/js/preview/main.js'],
            refresh: true,
        }),
        tailwindcss(),
        vue(),
    ],
    build: {
        // Conservative target for the CEF (Chromium) of CasparCG 2.4+; verified on 2.5.1 (CEF 142).
        target: 'chrome110',
    },
    server: {
        watch: {
            ignored: ['**/storage/framework/views/**'],
        },
    },
});
