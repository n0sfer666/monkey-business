'use strict';
'require baseclass';

function pad(n) {
  return (n < 10 ? '0' : '') + n;
}

function clock(d) {
  return pad(d.getHours()) + ':' + pad(d.getMinutes());
}

function stamp(ts) {
  var d = new Date(ts * 1000);

  return pad(d.getDate()) + '.' + pad(d.getMonth() + 1) + '.' + d.getFullYear() + ' ' + clock(d);
}

function origin(source, ts) {
  if (source === 'capture' && ts) return _('Captured from the device %s').format(stamp(ts));

  return _('Entered manually');
}

function draft(o) {
  if (o.saved) {
    var at = o.saved.captured_at ? _('captured %s').format(clock(new Date(o.saved.captured_at * 1000))) : '';

    return [_('Profile saved %s').format(stamp(o.saved.saved_at)), at];
  }
  if (o.captured) return [origin('capture', o.captured), _('check the values before saving')];

  return [_('Entered manually'), _('x-hwid is required')];
}

function profile(owner) {
  return [origin(owner.source, owner.captured_at)];
}

function left(secs) {
  var s = Math.max(0, Math.floor(secs));

  return pad(Math.floor(s / 60)) + ':' + pad(s % 60);
}

return baseclass.extend({
  stamp: stamp,
  draft: draft,
  profile: profile,
  left: left,
});
