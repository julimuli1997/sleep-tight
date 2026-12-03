process.env.NODE_ENV = 'test';
process.env.DATABASE_URL ??= 'postgres://sleep:sleep@127.0.0.1:5432/sleep_tight_test';
process.env.JWT_SECRET ??= 'test-secret-0123456789abcdef0123456789abcdef';
process.env.APPLE_BUNDLE_ID ??= 'com.julimuli1997.SleepTracker';
process.env.LOG_LEVEL ??= 'error';
