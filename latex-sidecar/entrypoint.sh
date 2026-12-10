#!/bin/bash
set -e

STAGING_DIR="/opt/staging/TinyTeX"
TARGET_DIR="/opt/TinyTeX"

# Check if the volume is empty (or missing the bin directory)
if [ ! -d "$TARGET_DIR/bin" ]; then
    echo "Info: $TARGET_DIR is empty or unpopulated. Copying TinyTeX from staging..."
    
    # Copy all files from staging to the volume
    # Use -a to preserve permissions/links
    cp -a "$STAGING_DIR/." "$TARGET_DIR/"
    
    # The staging tree carries the bin/current symlink (see the Dockerfile),
    # and cp -a copies it as a link.
    if [ ! -x "$TARGET_DIR/bin/current/tex" ]; then
        echo "Error: $TARGET_DIR/bin/current does not resolve to TinyTeX's binaries"
        exit 1
    fi

    echo "Success: TinyTeX volume populated."
else
    echo "Info: $TARGET_DIR is already populated. Skipping copy."
fi

# Ensure UID 1000 owns the volume content
echo "Info: Ensuring UID 1000 owns $TARGET_DIR"
chown -R 1000:1000 "$TARGET_DIR"
