import test from 'node:test';
import assert from 'node:assert/strict';

const crew = await import('../lib/bus_crew.js');

test('parseCrewFields normalizes valid numbers and trims names', () => {
  const res = crew.parseCrewFields({
    driverName: '  M. Kamal ',
    driverPhone: '077 123 4567',
    conductorName: 'A. Jiffry',
    conductorPhone: '+94 (77) 877-5252',
  });
  assert.deepEqual(res, {
    driverName: 'M. Kamal',
    driverPhone: '0771234567',
    conductorName: 'A. Jiffry',
    conductorPhone: '+94778775252',
  });
});

test('parseCrewFields accepts blank/omitted values and rejects invalid input',
  () => {
    assert.deepEqual(crew.parseCrewFields({}), {
      driverName: '',
      driverPhone: '',
      conductorName: '',
      conductorPhone: '',
    });
    assert.throws(() => crew.parseCrewFields({conductorPhone: '12345'}),
      /Sri Lankan number/);
    assert.throws(() => crew.parseCrewFields({driverName: 'A'.repeat(101)}),
      /at most 100/);
  });

test('busCrewSnapshot uses bus defaults or override and omits empty values',
  () => {
    const defaults = crew.busCrewSnapshot({
      driverName: 'Kamal',
      driverPhone: '0771112233',
      conductorName: '',
      conductorPhone: '+94778775252',
    });
    assert.deepEqual(defaults, {
      driverName: 'Kamal',
      driverPhone: '0771112233',
      conductorPhone: '+94778775252',
    });

    const overridden = crew.busCrewSnapshot(
      {driverName: 'Kamal', conductorPhone: '0778775252'},
      {
        driverName: 'Relief Driver',
        driverPhone: '0712223344',
        conductorName: '',
        conductorPhone: '',
      },
    );
    assert.deepEqual(overridden, {
      driverName: 'Relief Driver',
      driverPhone: '0712223344',
    });
  });

test('formatLocalPhone converts +94 numbers to local 0-prefix format', () => {
  assert.equal(crew.formatLocalPhone('+94778775252'), '0778775252');
  assert.equal(crew.formatLocalPhone('0778775252'), '0778775252');
  assert.equal(crew.formatLocalPhone('  '), null);
  assert.equal(crew.formatLocalPhone(null), null);
});

