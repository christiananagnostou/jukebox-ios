import copy
import plistlib
import unittest

from tools.add_source import ROOT
from tools.app_transport import app_plists, check_transport


class AppTransportTests(unittest.TestCase):
    def test_selected_default_and_conditional_plists_across_configurations(self):
        configurations = ['debug', 'release']
        objects = {
            'root': {'targets': ['app', 'tests']},
            'app': {'productType': 'com.apple.product-type.application', 'name': 'Jukebox',
                    'buildConfigurationList': 'configs'},
            'tests': {'productType': 'com.apple.product-type.bundle.ui-testing'},
            'configs': {'buildConfigurations': configurations},
            'debug': {'buildSettings': {'INFOPLIST_FILE': 'App/Info.plist'}},
            'release': {'buildSettings': {'INFOPLIST_FILE': '$(SRCROOT)/App/Info.plist',
                                          'INFOPLIST_FILE[sdk=iphoneos*]': 'App/Device.plist'}},
        }
        project = {'objects': objects, 'rootObject': 'root'}
        self.assertEqual(app_plists(project), {'App/Info.plist', 'App/Device.plist'})
        del objects['release']['buildSettings']['INFOPLIST_FILE']
        with self.assertRaises(ValueError):
            app_plists(project)

    def test_transport_rejects_widened_and_mistyped_settings(self):
        with (ROOT / 'App/Info.plist').open('rb') as stream:
            info = plistlib.load(stream)
        check_transport(info)
        for key, value in (
            ('NSAllowsArbitraryLoads', True), ('NSAllowsArbitraryLoadsForMedia', True),
            ('NSAllowsArbitraryLoadsInWebContent', True), ('NSAllowsLocalNetworking', 'YES'),
            ('NSExceptionDomains', {'example.org': {'NSExceptionAllowsInsecureHTTPLoads': True}}),
        ):
            with self.subTest(key=key), self.assertRaises(ValueError):
                check_transport({'NSAppTransportSecurity': {**info['NSAppTransportSecurity'], key: value}})
        invalid = copy.deepcopy(info)
        invalid['NSAppTransportSecurity']['NSExceptionDomains']['ts.net']['NSIncludesSubdomains'] = 1
        with self.assertRaises(ValueError):
            check_transport(invalid)
