<?php

declare(strict_types=1);

header('Content-Type: application/json');

echo json_encode([
    'status' => 'ok',
    'php' => PHP_MAJOR_VERSION.'.'.PHP_MINOR_VERSION,
], JSON_THROW_ON_ERROR);
