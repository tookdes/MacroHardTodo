var choices = ['', '📌', '📚', '🏠', '💼', '🛒', '✈', '❤', '🎯', '🎵', '🌱', '☕']
var colors = ['', '#3484e4', '#805ad5', '#d43e79', '#dd4814', '#d99812', '#26966d']
var symbols = {myday:'☀', tomorrow:'↗', important:'★', planned:'◷', all:'☷', completed:'✓'}
function accent(item) {
    var value = (item.theme || {}).accent
    return /^#[a-f0-9]{6}$/i.test(value) ? value : ''
}
