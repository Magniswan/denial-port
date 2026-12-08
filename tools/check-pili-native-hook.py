from pathlib import Path
import json
import subprocess

work = Path('/opt/pen-mobile-build')
app = work / 'piliplus'
previous = next(p for p in (app / '.dart_tool/hooks_runner/cnativeapi').rglob('input.json')
                if json.loads(p.read_text())['config']['extensions']['code_assets']['target_architecture'] == 'arm64')
data = json.loads(previous.read_text())
target = work / 'native-hook-check'
target.mkdir(exist_ok=True)
data['package_root'] = str(app / 'ports/cnativeapi') + '/'
data['user_defines'] = {'workspace_pubspec': {'base_path': str(app / 'pubspec.yaml'),
                        'defines': {'sysroot': str(work / 'sysroot')}}}
data['out_file'] = str(target / 'output.json')
data['out_dir_shared'] = str(target) + '/'
config = target / 'input.json'
config.write_text(json.dumps(data))
subprocess.run([work / 'flutter/bin/cache/dart-sdk/bin/dart',
    '--disable-dart-dev', '--packages=' + str(app / '.dart_tool/package_config.json'),
    app / 'ports/cnativeapi/hook/build.dart', '--config', config], cwd=app, check=True)
