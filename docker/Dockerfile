# CI and rehearsal image for lazagent_mcp (Linux).
#
# Why Arch and not Ubuntu: the package is written and tested against Lazarus
# 4.8 (IDEIntf, CodeTools, LazDebuggerFp, IDEPackage APIs). The Lazarus that
# Ubuntu 22.04/24.04 ship through apt is several majors older and does not
# build this package. Arch's extra repository carries exactly the pair the
# project targets - lazarus 4.8-1 and fpc 3.2.2-11 - and it is the same pair
# the development machine uses.
#
# libQt6Pas comes from its own package (qt6pas), and fpc links through gcc:
# both are needed for the IDE build, measured in the rehearsal.
#
# Run locally:
#   docker build -t lazagent-mcp-ci -f docker/Dockerfile docker
#   docker run --rm lazagent-mcp-ci ./ci_in_container.sh
FROM archlinux:latest

RUN pacman -Syu --noconfirm --needed \
      fpc lazarus qt6pas gcc make patch which python git \
      xorg-server-xvfb openbox wmctrl \
      xorg-fonts-misc ttf-dejavu fontconfig xdotool python-xlib \
    && pacman -Scc --noconfirm >/dev/null 2>&1

WORKDIR /work
COPY ci_in_container.sh /work/ci_in_container.sh
RUN chmod +x /work/ci_in_container.sh

CMD ["./ci_in_container.sh"]
