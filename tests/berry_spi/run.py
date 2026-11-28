#!/usr/bin/env python3
"""Build the real Berry VM with the SPI binding and mock GPIO/SPI; no hardware.

Run from any directory: python3 tests/berry_spi/run.py
Needs Python 3, a C/C++ compiler, and the repository's bundled Berry sources.
All generated files are confined to a temporary directory.
"""
from pathlib import Path
import os
import argparse
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--disabled', action='store_true', help='verify the module is absent without USE_BERRY_SPI')
parser.add_argument('--mirtek', action='store_true', help='also test the pure Star codec and compile Berry radio/gateway modules')
args = parser.parse_args()


def call(args, cwd=None):
    subprocess.run([str(a) for a in args], cwd=cwd, check=True)


with tempfile.TemporaryDirectory(prefix='berry-spi-test-') as tmp:
    work = Path(tmp)
    lib = ROOT / 'lib/libesp32'
    for name in ('berry', 'berry_mapping', 'berry_int64', 're1.5'):
        src = lib / name
        if name == 'berry':
            for part in ('src', 'default', 'tools/coc'):
                shutil.copytree(src / part, work / name / part)
        elif name == 're1.5':
            shutil.copytree(src, work / name)
        else:
            shutil.copytree(src / 'src', work / name / 'src')
    berry = work / 'berry'
    modtab = berry / 'default/be_modtab.c'
    text = modtab.read_text().replace('#include "../../berry_custom/src/modules.h"', '#define CUSTOM_NATIVE_MODULES\n#define CUSTOM_NATIVE_CLASSES')
    text = text.replace('/* default modules declare */',
                        'be_extern_native_module(spi);\n/* default modules declare */')
    text = text.replace('/* default modules register */',
                        '#ifdef USE_BERRY_SPI\n&be_native_module(spi),\n#endif\n/* default modules register */')
    modtab.write_text(text)
    extra = work / 'spi'
    extra.mkdir()
    shutil.copy(ROOT / 'lib/libesp32/berry_tasmota/src/be_spi_lib.c', extra)
    (berry / 'generate').mkdir()
    includes = [berry / 'src', berry / 'default', berry / 'generate',
                work / 'berry_mapping/src', work / 'berry_int64/src', work / 're1.5']
    source_dirs = [berry / 'src', berry / 'default', *includes[3:], extra]
    call([os.sys.executable, berry / 'tools/coc/coc', '-o', berry / 'generate',
          *source_dirs, '-c', berry / 'default/berry_conf.h'])
    flags = ['-DUSE_SPI', '-DUSE_BERRY_INT64',
             *([] if args.disabled else ['-DUSE_BERRY_SPI']),
             *[f'-I{d}' for d in includes]]
    objects = []
    for directory in source_dirs:
        for source in sorted(directory.glob('*.c')):
            if source.name == 'berry.c':  # supplies a CLI main(), use our harness
                continue
            obj = work / (str(len(objects)) + '.o')
            call([os.environ.get('CC', 'cc'), '-std=c99', '-O1', *flags, '-c', source, '-o', obj])
            objects.append(obj)
    harness = work / 'spi_test.o'
    call([os.environ.get('CXX', 'c++'), '-std=c++11', '-O1', *flags,
          f'-I{HERE / "include"}', f'-I{ROOT / "tasmota/tasmota_xdrv_driver"}',
          '-c', HERE / 'spi_test.cpp', '-o', harness])
    binary = work / 'spi-test'
    call([os.environ.get('CXX', 'c++'), *objects, harness, '-lm', '-ldl', '-o', binary])
    runtime = work / 'runtime'
    runtime.mkdir()
    if args.mirtek:
        for name in ('cc1101.be', 'mirtek_star.be', 'mirtek.be'):
            shutil.copy(ROOT / 'tasmota/berry/drivers' / name, runtime / name)
        shutil.copy(HERE / 'mirtek_star_test.be', runtime)
    test_env = os.environ.copy()
    if args.mirtek:
        test_env['BERRY_SPI_TEST_MIRTEK'] = '1'
    subprocess.run([str(binary)], cwd=runtime, env=test_env, check=True)
