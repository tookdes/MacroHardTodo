"""Source-level UIKit release gates for hosts without the iPhoneOS SDK."""
from pathlib import Path
import re
import unittest


SRC = Path(__file__).resolve().parents[1] / 'MacroHardTodo'


def source(name):
    return (SRC / (name + '.m')).read_text(encoding='utf-8')


class UIKitContracts(unittest.TestCase):
    def test_restores_every_smart_list(self):
        lists = source('MHTListsViewController')
        navigation = source('MHTAppDelegate').split('@implementation')[0]
        keys = re.search(r'for \(NSString \*key in @\[(.*?)\]\)', lists).group(1)
        for view in re.findall(r'@"(\w+)"', keys):
            self.assertIn('@"' + view + '"', navigation)

    def test_ios6_api_boundary(self):
        for path in SRC.glob('*.[mh]'):
            with self.subTest(file=path.name):
                self.assertNotRegex(path.read_text(encoding='utf-8'),
                                    r'\b(?:NSURLSession\w*|UIAlertController|UIStackView|'
                                    r'UIVisualEffectView|NSLayoutAnchor|UIContextualAction)\b')

    def test_span_todo_completion_and_read_only_schedule(self):
        detail = source('MHTDetailViewController')
        event = re.search(r'static BOOL Event\([^)]*\)\s*\{([^}]+)\}', detail).group(1)
        self.assertIn('[@"kind"] isEqual:@"event"', event)
        self.assertNotIn('startDate', event)
        completion = source('MHTUI').split('BOOL MHTSetCompleted(')[1].split('NSDictionary *original')[0]
        self.assertIn('[@"kind"] isEqual:@"event"', completion)
        self.assertNotIn('startDate', completion)
        self.assertIn('Event(task) || String(task[@"startDate"]).length', detail)
        picker = detail.split('- (void)editDue:')[1].split('- (void)setReminder:')[0]
        self.assertLess(picker.index('ReadOnlySchedule(task)'), picker.index('task[@"dueDate"] ='))

    def test_step_draft_survives_failed_save(self):
        detail = source('MHTDetailViewController')
        submit = detail.split('textFieldShouldReturn:')[1].split('#pragma mark')[0]
        self.assertIn('field.markedTextRange', submit)
        failure = re.search(r'if \(!\[self save:task\]\)\s*\{([^}]+)\}', submit)
        self.assertIsNotNone(failure)
        self.assertIn('setDictionary:original', failure.group(1))
        self.assertIn('return NO;', failure.group(1))
        self.assertGreater(submit.index('field.text = @""'), failure.end())

    def test_detail_swipe_keeps_the_original_snapshot(self):
        detail = source('MHTDetailViewController')
        refresh = detail.split('- (void)refresh {')[1].split('self.snapshot =')[0]
        self.assertRegex(refresh, r'if \(self.swiping\b[^)]*\) return;')
        self.assertRegex(detail, r'willBeginEditingRowAtIndexPath:[^{]+\{\s*self.swiping = YES;')
        self.assertRegex(detail, r'didEndEditingRowAtIndexPath:[^{]+\{\s*self.swiping = NO;\s*\[self requestRefresh\]')

    def test_linen_grouped_tables_use_high_contrast_headers_and_footers(self):
        for name in ('MHTSettingsViewController', 'MHTDetailViewController'):
            src = source(name)
            self.assertIn('viewForHeaderInSection:', src)
            self.assertIn('heightForHeaderInSection:', src)
            self.assertIn('groupedHeaderView:', src)
        for name in ('MHTWebDAVViewController', 'MHTProfileViewController'):
            src = source(name)
            self.assertIn('viewForFooterInSection:', src)
            self.assertIn('heightForFooterInSection:', src)
            self.assertIn('groupedFooterView:', src)
        theme = source('MHTTheme')
        self.assertNotIn('boundingRectWithSize:', theme)
        self.assertIn('UITableViewAutomaticDimension', theme)

    def test_profile_and_settings_avoid_nil_subscript_writes(self):
        profile = source('MHTProfileViewController')
        self.assertNotIn('local[@"name"] = settings', profile)
        self.assertNotIn('local[@"subtitle"] = settings', profile)
        self.assertNotIn('local[@"avatar"] = settings', profile)
        self.assertNotIn('value[key] = ProfileChange', profile)
        self.assertNotIn('db[@"settings"][localKey] =', profile)
        self.assertIn('SettingSet(', profile)
        settings = source('MHTSettingsViewController')
        self.assertNotIn('settings[storageKey] = old', settings)
        self.assertNotIn('settings[_choiceKey] = previous', settings)
        self.assertIn('SettingSet(', settings)

    def test_dark_mode_styles_paper_search_and_grouped_surfaces(self):
        theme = source('MHTTheme')
        self.assertIn('paperRow', theme)
        self.assertIn('styleSearchBar:', theme)
        self.assertIn('styleGroupedTable:', theme)
        self.assertIn('styleGroupedCell:', theme)
        self.assertIn('styleGroupedAccessory:', theme)
        self.assertIn('UIKeyboardAppearanceAlert', theme)
        self.assertIn('styleSearchBar:', source('MHTListsViewController'))
        tasks = source('MHTTasksViewController')
        self.assertIn('self.paperDark', tasks)
        self.assertIn('paperTextColor', tasks)
        self.assertIn('paperDetailColor:', tasks)
        self.assertIn('styleGroupedTable:', source('MHTDetailViewController'))
        self.assertIn('styleGroupedTable:', source('MHTSettingsViewController'))
        self.assertIn('styleGroupedTable:', source('MHTWebDAVViewController'))
        self.assertIn('styleGroupedTable:', source('MHTProfileViewController'))


if __name__ == '__main__':
    unittest.main()
