"""Build a private universal framework from pinned, build-time dependencies."""
import importlib.util
import json
import marshal
import os
from pathlib import Path
import plistlib
import shutil
import struct
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from zipfile import ZipFile, ZIP_DEFLATED

root, scripts, dest = map(Path, sys.argv[1:])
base = dest/'Versions/A'
resources, native = base/'Resources', base/'Frameworks'
resources.mkdir(parents=True)
native.mkdir()
for name in ('HomeEngine', 'Resources', 'Frameworks'):
    (dest/name).symlink_to('Versions/Current/'+name)
(dest/'Versions/Current').symlink_to('A')
info = dict(CFBundleIdentifier=os.environ.get("HOT_BUNDLE_ID", "org.example.hereorthere") + ".HomeEngine", CFBundleExecutable="HomeEngine",
            CFBundlePackageType="FMWK", CFBundleVersion="1", CFBundleShortVersionString="1.0",
            CFBundleName="HomeEngine", CFBundleInfoDictionaryVersion="6.0", LSMinimumSystemVersion="14.0")
(resources/'Info.plist').write_bytes(plistlib.dumps(info))
arches = ['aarch64','x86_64']
interpreters = [root/'managed'/('cpython-3.13.9-macos-'+a+'-none')/'lib' for a in arches]
vendor = [root/'vendor'/a for a in arches]
stdlib = interpreters[0]/'python3.13'
files = {}
extension_names = {}
unused = {'tests','test','__pycache__','benchmarks','site-packages','idlelib','tkinter',
          'turtledemo','ensurepip','venv','lib2to3','distutils','_testdata'}

def include(path):
    if path.as_posix() in ("numpy/_core/tests/__init__.py", "numpy/_core/tests/_natype.py"):
        return True
    if any(x in unused for x in path.parts) or (path.suffix == '.so' and path.name.startswith(('_test','test_'))):
        return False
    if path.parts[0]=='scipy' and len(path.parts)>2 and path.parts[1] in (
        'datasets','io','odr','cluster','signal','misc'):
        return False
    return True

for package in ('numpy','scipy','shapely'):
    for f in sorted((vendor[0]/package).rglob('*')):
        rel=f.relative_to(vendor[0])
        if not include(rel): continue
        if f.suffix == '.so':
            module = '.'.join((*rel.parts[:-1],f.name.split('.')[0]))
            name = module+'.so'
            extension_names[module]=name
        elif f.suffix == '.dylib':
            name=f.name
        else:
            continue
        assert name not in files
        files[name]=[folder/rel for folder in vendor]
files['HomeEngine']=[p/'libpython3.13.dylib' for p in interpreters]
cv, = (root/'cvbuild/lib').rglob('cv2*.so')
files['cv2.so']=[cv]
extension_names['cv2']='cv2.so'

def run(*args):
    return subprocess.check_output(args, text=True, stderr=subprocess.PIPE)

def universal(item):
    name, source = item
    out = (base if name=='HomeEngine' else native)/name
    if len(source)>1:
        run('lipo','-create',*source,'-output',out)
    else:
        shutil.copyfile(source[0],out)
    out.chmod(0o755)
    assert set(run('lipo','-archs',out).split())=={'arm64','x86_64'},name
    deps = {line.strip().split(' (compatibility')[0] for line in run('otool','-arch','all','-L',out).splitlines()
            if line.startswith('\t') and not line.startswith(('\t/System/', '\t/usr/lib/'))}
    flags=[]
    if name=='HomeEngine':
        flags+=['-id','@rpath/HomeEngine.framework/Versions/A/HomeEngine']
    elif name.endswith('.dylib'):
        flags+=['-id','@loader_path/'+name]
    for dep in sorted(deps):
        target=Path(dep).name
        if target==name or target=='libpython3.13.dylib' and name=='HomeEngine':
            continue
        assert target in files, (name,dep)
        replacement = '@loader_path/'+target
        if dep!=replacement:
            flags+=['-change',dep,replacement]
    if flags: run('install_name_tool',*flags,out)
    # Remove symbol tables containing paths from the producer's build machine.
    run('strip','-S','-x',out)

with ThreadPoolExecutor(max_workers=5) as pool:
    list(pool.map(universal,files.items()))

def bytecode(package, label, source):
    # Use stable logical file names. The scan directory is never on sys.path.
    code=compile(source,label,'exec',dont_inherit=True)
    package.writestr(label+'c', importlib.util.MAGIC_NUMBER+struct.pack('<III',0,0,0)+marshal.dumps(code))

with ZipFile(resources/'runtime.zip','w',compression=ZIP_DEFLATED,compresslevel=4) as z:
    # The ZIP importer needs directory entries for namespace packages.
    dirs = {"numpy/_core/tests"}
    for key in extension_names:
        dirs.update('/'.join(key.split('.')[:n]) for n in range(1, len(key.split('.'))))
    for folder in sorted(dirs):
        z.writestr(folder+'/',b'')
    for folder, top in [(stdlib,stdlib),*((vendor[0]/p,vendor[0]) for p in ('numpy','scipy','shapely'))]:
        for f in sorted(folder.rglob('*.py')):
            rel=f.relative_to(top)
            if include(rel) and not f.name.startswith('_sysconfigdata'):
                bytecode(z,str(rel),f.read_bytes())
    for name in ('reconstruct','reconstruct_cloud','align_walks','register','scene','fixtures','finishes','platforms'):
        bytecode(z,name+'.py',(scripts/(name+'.py')).read_bytes())
    # SciPy inspects the host ABI. Keep host build directories out of the app.
    import sysconfig
    variables = {k:sysconfig.get_config_var(k) for k in ('EXT_SUFFIX','SOABI','Py_GIL_DISABLED','Py_DEBUG','SIZEOF_VOID_P')}
    bytecode(z,'_sysconfigdata__darwin_darwin.py','build_time_vars = '+repr(variables))
    bytecode(z,'home_bootstrap.py',Path(__file__).with_name('home_bootstrap.py').read_bytes())
    bytecode(z,'native_modules.py','NAMES = '+repr(extension_names))

notices=[]
def license(name,version,key,*texts):
    text='\n\n'.join(x.read_text(errors='replace') for x in texts)
    notices.append(dict(title=name,packages=[dict(name=name,version=version,license=key)],text=text))
license('Python','3.13.9','PSF',stdlib/'LICENSE.txt')
license('OpenCV','4.11.0','Apache-2.0',root/'cvsrc/LICENSE')
jpeg=root/'cvsrc/3rdparty/libjpeg-turbo'
license('libjpeg-turbo','3.0.3','IJG, BSD, zlib',jpeg/'LICENSE.md',jpeg/'README.ijg')
license('zlib','1.3.1','Zlib',root/'cvsrc/3rdparty/zlib/LICENSE')
for name,version,key in [('NumPy','2.2.6','BSD-3-Clause'),('SciPy','1.15.3','BSD-3-Clause'),('Shapely','2.1.2','BSD-3-Clause, LGPL')]:
    paths=[sorted((v/f'{name.lower()}-{version}.dist-info').rglob('LICENSE*')) for v in vendor]
    assert paths[0]
    unique={f.read_bytes():f for group in paths for f in group}
    license(name,version,key,*unique.values())
(resources/'Licenses.json').write_text(json.dumps(notices))
print('Embedded',len(extension_names),'native modules and the offline solver')
