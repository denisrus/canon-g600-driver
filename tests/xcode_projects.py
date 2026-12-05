#!/usr/bin/env python3
"""Validate the driver Xcode project, target inputs and shared schemes without building."""
import json
from pathlib import Path
import subprocess
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
PROJECTS = [ROOT / 'G680Native.xcodeproj']

for project in PROJECTS:
    data = json.loads(subprocess.check_output(
        ['/usr/bin/plutil', '-convert', 'json', '-o', '-', str(project / 'project.pbxproj')]))
    objects = data['objects']
    settings = objects[data['rootObject']]
    locations = {}
    visited = set()

    def walk(identifier, parent):
        assert identifier not in visited, f'Duplicate navigator entry: {identifier}'
        visited.add(identifier)
        item = objects[identifier]
        tree = item.get('sourceTree', '<group>')
        if tree in ['SDKROOT', 'BUILT_PRODUCTS_DIR']:
            return
        assert tree == '<group>', f'Use group-relative file references: {item}'
        path = (parent / item.get('path', '')).resolve()
        if item['isa'] == 'PBXGroup':
            assert path.is_dir(), f'Missing group directory: {path}'
            for child in item.get('children', []):
                walk(child, path)
        else:
            assert path.is_file(), f'Missing file: {path}'
            assert item['path'] == Path(item['path']).name, f'Put the directory path on its group: {item}'
            locations[identifier] = path

    walk(settings['mainGroup'], project.parent)
    targets = {identifier: objects[identifier] for identifier in settings['targets']}
    assert {'g680native', 'g680-icc-raster'}.isdisjoint(target['name'] for target in targets.values())
    configurations = {}
    for identifier in objects[settings['buildConfigurationList']]['buildConfigurations']:
        configuration = objects[identifier]
        configurations[configuration['name']] = configuration['buildSettings']
        assert objects[configuration['baseConfigurationReference']]['path'] == 'Version.xcconfig'

    build_files = set()
    for identifier, target in targets.items():
        for dependency in target.get('dependencies', []):
            assert objects[dependency]['target'] in targets, f'Foreign target dependency in {target["name"]}'
        for phase_id in target.get('buildPhases', []):
            phase = objects[phase_id]
            for build_id in phase.get('files', []):
                build_files.add(build_id)
                reference = objects[build_id]['fileRef']
                assert reference in visited, f'Input missing from navigator in {target["name"]}'
                if phase['isa'] == 'PBXSourcesBuildPhase':
                    assert reference in locations, f'Missing source in {target["name"]}'
        names = set()
        for config_id in objects[target['buildConfigurationList']]['buildConfigurations']:
            configuration = objects[config_id]
            names.add(configuration['name'])
            build = {**configurations[configuration['name']], **configuration['buildSettings']}
            for key in ['SWIFT_OBJC_BRIDGING_HEADER', 'INFOPLIST_FILE']:
                if key in build:
                    path = Path(build[key].replace('$(SRCROOT)', str(project.parent)))
                    assert path.is_file(), f'Missing {key} for {target["name"]}: {path}'
        assert names == {'Debug', 'Release'}, (target['name'], names)
    assert build_files == {identifier for identifier, obj in objects.items() if obj['isa'] == 'PBXBuildFile'}

    covered = set()
    for path in (project / 'xcshareddata/xcschemes').glob('*.xcscheme'):
        scheme = ET.parse(path)
        for reference in scheme.iter('BuildableReference'):
            identifier = reference.attrib['BlueprintIdentifier']
            assert identifier in targets, f'Stale scheme target: {path}'
            assert reference.attrib['ReferencedContainer'] == 'container:' + project.name
            assert reference.attrib['BlueprintName'] == targets[identifier]['name']
            product = targets[identifier].get('productReference')
            if product:
                assert reference.attrib['BuildableName'] == objects[product]['path']
            covered.add(identifier)
        launch = scheme.find('LaunchAction')
        assert launch is not None
        if launch.attrib.get('useCustomWorkingDirectory') == 'YES':
            assert launch.find('BuildableProductRunnable') is not None, (
                f'Build-only scheme uses a custom launch directory: {path}')
            directory = launch.attrib['customWorkingDirectory'].replace('$(PROJECT_DIR)', str(project.parent))
            assert Path(directory).resolve() == ROOT
    assert covered == targets.keys(), f'Targets without shared schemes: {targets.keys() - covered}'
    print(f'PASS: {project.name}: {len(targets)} targets, Debug/Release inputs, folder-relative files and shared schemes')
