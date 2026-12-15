"""Installed GTK4Native SDK hooks for ProjectCenter's PBX compiler.

These are toolchain capabilities, not application target/source declarations.
"""
from pathlib import Path
import shlex
import subprocess
import sys

ROOT = Path(__file__).resolve().parent
SOURCES = [ROOT / 'FontToolsPlatform.m']
REPLACED_FRAMEWORKS = {'Sparkle': 'macOS updater is disabled in GNUstep source builds',
                       'WebKit': 'using the GTK4Native web view adapter'}


def compiler_flags():
    return ['-I' + str(ROOT), '-include', str(ROOT / 'FontToolsPlatform.h'),
            *shlex.split(subprocess.check_output(['pkg-config', '--cflags', 'gtk4-x11'], text=True))]


def link_flags():
    # FontToolsPlatform.h takes CoreFoundation from gnustep-corebase.
    return ['-lz', '-ldispatch', '-lgnustep-corebase']


def framework_flags(frameworks):
    package = 'webkitgtk-6.0'
    if 'WebKit' not in frameworks or subprocess.run(['pkg-config', '--exists', package]).returncode:
        return [], []
    cflags = shlex.split(subprocess.check_output(['pkg-config', '--cflags', package], text=True))
    libs = shlex.split(subprocess.check_output(['pkg-config', '--libs', package], text=True))
    return ['-DGTK4_NATIVE_WEBKIT', *cflags], libs


def build_inputs():
    return [path for path in ROOT.rglob('*') if path.suffix in ('.h', '.m', '.py')]


def prepare_resources(resources):
    # Modern XIB decoding and native split hierarchy remain provider-owned.
    subprocess.run([sys.executable, str(ROOT / 'prepare-fontviewer-resources.py'), str(resources)], check=True)
