# Whether the box is as it should be: its root, its login user, its units and
# what the image and the box add as checks. Reports only.
[group('system')]
[no-exit-message]
health:
    @/usr/libexec/mybox/health-check
