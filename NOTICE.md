# APOGEE 0.5.0 | Distribution notices

Copyright © 2026 liszenx

APOGEE is free software under the GNU General Public License, version 3. You may use, modify and redistribute it under those terms. It comes without warranty, including any implied warranty of merchantability or fitness for a particular purpose. See LICENSE or docs/GPL-3.0.txt.

Project source is available at https://github.com/liszenx/APOGEE. The Windows preview includes its matching application source in docs/APOGEE-0.5.0-source.zip. Use that archive for the installed version. The default branch can change.

## Components in the Windows preview

- OpenRocket 24.12, copyright Sampo Niskanen and contributors. GPLv3 or later with additional permission for data files. See OPENROCKET-LICENSE.txt and docs/OpenRocket-notices.txt. The PDF exporter uses iText 5.5.13.3 (AGPLv3) from the unmodified JAR. APOGEE retains the iText producer metadata. See docs/AGPL-3.0.txt and retain the iText producer line on PDFs made or modified with iText.
- Qt 6.8.3, including Qt Quick 3D, Qt for Python and Shiboken. The Qt Company and contributors. This build uses the open-source editions. Module terms and bundled library credits are in docs/Qt-notices.txt. Qt Quick 3D is used under GPLv3.
- GCC and MinGW-w64 runtimes, including winpthreads. See docs/MinGW-notices.txt for the GCC Runtime Library Exception, copyright and permission notices.
- Eclipse Temurin 17.0.21+9. The jlink runtime is built by build.py. See runtime/legal for GPLv2, applicable Classpath and assembly exceptions, and individual module notices.
- CPython 3.12.10, Python Software Foundation and contributors. See desktop/LICENSE.txt for Python and bundled libraries.
- Gson 2.11.0, Google and contributors. See docs/Apache-2.0.txt.
- Microsoft runtime files and D3DCompiler are subject to Microsoft's own terms. The APOGEE license does not grant redistribution rights for those files.

## Source and build information

The [dependency source index](docs/Source-index.txt) lists the exact upstream archives and SHA-256 checksums collected for this build. It includes OpenRocket, iText, Qt, PySide, Temurin, its build scripts and Gson. See [build instructions](README.md#build-on-windows) for the local toolchain. See docs/Java-sources.txt and docs/Java-notices.txt for additional dependency sources and notices, including ICU 72.1. These lists do not establish redistribution clearance for every nested component.

APOGEE is independent of OpenRocket and Apogee Components. Neither endorses this project. The all-in-one Windows build is for local testing while third-party redistribution review is open.
