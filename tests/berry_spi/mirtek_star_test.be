# Synthetic meter address, readings and status fields; no captured meter packets.
import mirtek_star
import math
var s=mirtek_star()
assert(s.crc(bytes())==0 && size(s.feed(bytes()))==0)
assert(s.request(12345,bytes('00000000'),5,0,0xFF09)==bytes('1073552100393009FF0500000000002355'))
assert(s.request(12345,bytes('00000000'),0x2B,0,0xFFFF)==bytes('10735521003930FFFF2B00000000006755'))
assert(s.request(0x7355,bytes('73735555'),5,0,0xFF09)==bytes('16735521007311732209FF05732273227311731100CD55'))
var energy=bytes('73551E0009FF3930050000000000020100010040E2010040E20100A0860100A05B000000000000000000006B55')
var instant=bytes('73551E00FFFF39302B000000000001000100D204003702008813B603D8593C5A7459D20400290900800D006555')
var e=s.decode(energy,12345,5,0,0xFF09)
assert(e['TariffSum']=='1234.56' && e['T1']=='1000.00' && e['T2']=='234.56')
var p=s.decode(instant,12345,0x2B,0,0xFFFF)
assert(math.abs(p['Cos']-0.950)<0.00001 && math.abs(p['V1']-230.00)<0.001)
assert(math.abs(p['I2']-2.345)<0.00001 && p['P']==1234)
# Escape pairs split at every possible boundary, including repeated markers.
var response=bytes('7355010009FF55730573735555000055')
response[size(response)-2]=s.crc(response[2..size(response)-3])
var wire=s.encode(response)
for split:1..size(wire)-1
 s.reset()
 var a=s.feed(wire[0..split-1])
 var b=s.feed(wire[split..size(wire)-1])
 assert(size(a)==0 && size(b)==1 && b[0]==response)
end
s.reset()
assert(size(s.feed(energy[0..20]))==0)
assert(s.feed(energy[21..size(energy)-1])[0]==energy)
var bad=energy.copy()
bad[20]=bad[20]^1
s.reset()
assert(size(s.feed(s.encode(bad)))==0)
var rejected=false
try s.decode(energy,12346,5,0,0xFF09) except .. rejected=true end
assert(rejected)
var large=bytes('FFFFFFFF')
assert(s.decimal32(large,0,2)=='42949672.95')
assert(s.decimal32(bytes('00000080'),0,0)=='2147483648')

var negative=instant.copy()
negative[27]=negative[27]|0x80
negative[size(negative)-2]=s.crc(negative[2..size(negative)-3])
assert(s.decode(negative,12345,0x2B,0,0xFFFF)['Cos']<0)
var error=energy[0..12]
error[2]=0
error[12]=1
error.add(s.crc(error[2..12]))
error.add(0x55)
var reason=nil
try s.decode(error,12345,5,0,0xFF09) except .. as e,m reason=e end
assert(reason=='meter_error')
var short=energy[0..38]
short[2]=26
short.add(s.crc(short[2..38]))
short.add(0x55)
rejected=false
try s.decode(short,12345,5,0,0xFF09) except .. rejected=true end
assert(rejected)

return 'PASS: Star requests, reference values, escapes at every split, CRC/address rejection and unsigned u32'
