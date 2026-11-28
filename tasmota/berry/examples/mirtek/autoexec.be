# Mirtek gateway bootstrap. Native SPI and GPIO configuration are persistent.
var meter=nil
try
  import json
  import mirtek
  var config_file=open('/mirtek_config.json','r')
  var options=json.load(config_file.read())
  config_file.close()
  meter=mirtek(options)
  log('Mirtek Berry gateway ready',2)
except .. as e,m
  log('Mirtek startup failed: '+str(e)+': '+str(m),2)
end
