'use strict';
'require baseclass';
'require view.monkey-business.vendor.qrcode as vendor';

var NS = 'http://www.w3.org/2000/svg';

function matrix(text) {
  var qr = vendor.create(0, 'M');
  var rows = [];

  qr.addData(text, 'Byte');
  qr.make();
  for (var r = 0, n = qr.getModuleCount(); r < n; r++) {
    var row = '';

    for (var c = 0; c < n; c++) row += qr.isDark(r, c) ? '1' : '0';
    rows.push(row);
  }

  return rows;
}

function path(rows) {
  var d = [];

  rows.forEach(function (row, r) {
    row.replace(/1+/g, function (run, c) {
      d.push('M' + c + ' ' + r + 'h' + run.length + 'v1h-' + run.length + 'z');

      return run;
    });
  });

  return d.join('');
}

function render(text, label) {
  var rows = matrix(text);
  var svg = document.createElementNS(NS, 'svg');
  var shape = document.createElementNS(NS, 'path');

  svg.setAttribute('viewBox', '0 0 ' + rows.length + ' ' + rows.length);
  svg.setAttribute('role', 'img');
  svg.setAttribute('aria-label', label);
  svg.setAttribute('shape-rendering', 'crispEdges');
  shape.setAttribute('d', path(rows));
  shape.setAttribute('fill', '#111418');
  svg.appendChild(shape);

  return svg;
}

return baseclass.extend({
  matrix: matrix,
  path: path,
  render: render,
});
