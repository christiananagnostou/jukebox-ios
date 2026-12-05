import json
import plistlib
import subprocess

from tools.add_source import PROJECT, ROOT, safe_path


def app_plists(project):
    objects = project['objects']
    targets = [objects[key] for key in objects[project['rootObject']]['targets']]
    app, = [target for target in targets
            if target.get('productType') == 'com.apple.product-type.application'
            and target.get('name') == 'Jukebox']
    configurations = objects[app['buildConfigurationList']]['buildConfigurations']
    if not configurations:
        raise ValueError('The app has no build configurations')
    paths = set()
    for key in configurations:
        settings = objects[key]['buildSettings']
        if not settings.get('INFOPLIST_FILE'):
            raise ValueError('The app needs an explicit Info.plist for each configuration')
        for setting, value in settings.items():
            if setting == 'INFOPLIST_FILE' or setting.startswith('INFOPLIST_FILE['):
                for prefix in ('$(SRCROOT)/', '${SRCROOT}/', '$(PROJECT_DIR)/', '${PROJECT_DIR}/'):
                    value = value.removeprefix(prefix)
                if not value.startswith('App/') or not value.endswith('.plist'):
                    raise ValueError(f'Unresolved app Info.plist path: {value}')
                paths.add(value)
    return paths


def check_transport(info):
    ats = info.get('NSAppTransportSecurity')
    if not isinstance(ats, dict):
        raise ValueError('Missing App Transport Security settings')
    for name in ('NSAllowsArbitraryLoads', 'NSAllowsArbitraryLoadsForMedia',
                 'NSAllowsArbitraryLoadsInWebContent'):
        if ats.get(name, False) is not False:
            raise ValueError(f'{name} must be false or absent')
    if type(ats.get('NSAllowsLocalNetworking', False)) is not bool:
        raise ValueError('NSAllowsLocalNetworking must be a boolean')
    expected = {
        '100.64.0.0/10': {'NSExceptionAllowsInsecureHTTPLoads'},
        'ts.net': {'NSExceptionAllowsInsecureHTTPLoads', 'NSIncludesSubdomains'},
    }
    domains = ats.get('NSExceptionDomains')
    if not isinstance(domains, dict) or domains.keys() != expected.keys():
        raise ValueError('Unexpected HTTP exception domains')
    for domain, flags in expected.items():
        values = domains[domain]
        if not isinstance(values, dict) or values.keys() != flags or any(v is not True for v in values.values()):
            raise ValueError(f'Unexpected transport settings for {domain}')


def main():
    project = json.loads(subprocess.check_output(
        ['plutil', '-convert', 'json', '-o', '-', '--', safe_path(ROOT, PROJECT)]))
    for name in sorted(app_plists(project)):
        with safe_path(ROOT, name).open('rb') as stream:
            try:
                check_transport(plistlib.load(stream))
            except ValueError as error:
                raise ValueError(f'{name}: {error}') from error
        print(f'Checked transport settings in {name}')


if __name__ == '__main__':
    main()
