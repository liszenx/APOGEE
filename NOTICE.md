# Local preview dependencies

APOGEE source is offered under GNU GPL version 3. See LICENSE. This is a local testing build. Review third-party rights and assemble corresponding dependency sources before external distribution. The source archive covers APOGEE itself.

- OpenRocket 24.12 by Sampo Niskanen and contributors, GPL v3 or later with additional permission. See OPENROCKET-LICENSE.txt. The build copies the installed, unmodified OpenRocket-24.12.jar, including examples and the bundled database. The matching source tree is in .tools/openrocket at upstream release-24.12, commit 133b558de556f0282f51c3f53f3b3fc633b4310a.
- Gson 2.11.0 from Maven Central in .tools/gson.jar, Apache License 2.0. See docs/Apache-2.0.txt.
- Eclipse Temurin 17.0.21+9 runtime created by jlink. See runtime/legal.
- Qt 6.8.3 MinGW 64-bit, Qt Quick 3D, Shader Tools, SVG, Quick Timeline and MinGW 13.1 from the Qt SDK in .tools/Qt. Qt for Python 6.8.3 and Shiboken installed in .tools. Qt license options vary by module. This project uses GPL v3. Check the Qt distribution and runtime notices before release.
- Python 3.12.10 Windows x64 embeddable distribution in .tools/python.zip, see desktop/LICENSE.txt.
- Build environment uses Python 3.12, aqtinstall, CMake and Ninja installed in .tools, WiX 3.14.1 binaries in .tools/wix and Git. See build.py and stage.py for paths and SHA-256 checks.
- inventory.sha256 lists the shipped files. SHA256SUMS.txt beside the installer covers the MSI and application source archive. Neither is a digital signature.
