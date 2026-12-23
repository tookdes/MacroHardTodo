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


if __name__ == '__main__':
    unittest.main()
