<?php

// PIE publishes Turbo under the PHPStan release number, not the extension's build ID.
$phpstan = isset($argv[1]) ? $argv[1] : '';
if (PHP_VERSION_ID < 80200 || PHP_VERSION_ID >= 80700 || PHP_DEBUG || PHP_INT_SIZE !== 8
    || !preg_match('/^\d+\.\d+\.\d+$/', $phpstan)) {
    exit(1);
}

$minimum = PHP_VERSION_ID < 80300 ? '2.3.3' : (PHP_VERSION_ID >= 80600 ? '2.3.1' : '2.2.6');
if (version_compare($phpstan, $minimum, '<')) {
    exit(1);
}

// Only request releases that ship a prebuilt binary for this PHP build.
if (PHP_OS === 'Darwin' && (PHP_ZTS
    || (php_uname('m') !== 'arm64' && version_compare($phpstan, '2.2.14', '>=')))) {
    exit(1);
}
if (PHP_OS === 'Linux' && PHP_ZTS
    && version_compare($phpstan, '2.2.15', '>=') && version_compare($phpstan, '2.3.1', '<')) {
    exit(1);
}
