set shell := ["sh", "-c"]

version := "2.0.0"

# Build the Asset Store ZIP: addons/async_socket with the library, docs and examples.
bundle v=version:
    rm -f "dist/async_socket-{{v}}.zip"
    rm -rf dist/stage
    mkdir -p dist/stage/addons/async_socket/examples
    cp addons/async_socket/*.gd dist/stage/addons/async_socket/
    cp examples/*.gd dist/stage/addons/async_socket/examples/
    cp README.md dist/stage/addons/async_socket/README.md
    cp LICENSE.md dist/stage/addons/async_socket/LICENSE.md
    cd dist/stage && 7z a -tzip -mx=9 "../../dist/async_socket-{{v}}.zip" addons
    rm -rf dist/stage
    @echo "built dist/async_socket-{{v}}.zip"

# Remove build output.
clean:
    rm -rf dist
