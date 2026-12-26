'use strict';
'require baseclass';

function legacy(node) {
  var range = document.createRange();
  var sel = window.getSelection();

  range.selectNodeContents(node);
  sel.removeAllRanges();
  sel.addRange(range);

  return !!(document.execCommand && document.execCommand('copy'));
}

return baseclass.extend({
  copy: function (node) {
    var text = node.textContent;

    if (!window.isSecureContext || !navigator.clipboard) return Promise.resolve(legacy(node));

    return navigator.clipboard.writeText(text).then(
      function () {
        return true;
      },
      function () {
        return legacy(node);
      },
    );
  },
});
