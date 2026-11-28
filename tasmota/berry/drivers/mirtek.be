# Read-only Mirtek Star gateway. One outstanding transaction, bounded retries.
class Mirtek
  var radio, star, address, pin, period, next_poll, gap, queue, pending
  var deadline, attempt, last_error, samples, received_at, capture, counters
  var fast, running, timeout_ms, last_frame
  def init(options)
    import cc1101
    import mirtek_star
    import json
    self.address=options.find('address',12345)
    self.pin=bytes(options.find('pin','00000000'))
    if size(self.pin)!=4 || self.address<0 || self.address>=0xFFFF
      raise 'value_error','invalid Mirtek address/PIN'
    end
    self.period=options.find('period',600)
    if self.period<0 || self.period>86400 raise 'value_error','invalid poll period' end
    self.timeout_ms=options.find('timeout_ms',2000)
    if self.timeout_ms<100 || self.timeout_ms>10000 raise 'value_error','invalid response timeout' end
    self.star=mirtek_star()
    self.queue=[]
    self.pending=nil
    self.attempt=0
    self.last_error=nil
    self.last_frame=nil
    self.samples={}
    self.received_at={}
    self.capture=[]
    self.counters={'ok':0,'failed':0,'retries':0,'rejected':0}
    self.running=false
    self.radio=cc1101(options)
    try
      # Exact 47-byte profile from the working gateway, including original FEC bit.
      self.radio.configure(bytes('0D2E064FD3913C004100160F00108B54D98313D2AA31070C08166C034091876BF85610E92A001F410059593F813509'),0xC4)
    except .. as e,m
      self.radio.close()
      raise e,m
    end
    self.next_poll=tasmota.millis(self.period*1000)
    self.gap=tasmota.millis()
    self.fast=/->self.loop()
    tasmota.add_driver(self)
    tasmota.add_fast_loop(self.fast)
    tasmota.add_cmd('MirtekRead',def(cmd,idx,payload)
      import json
      import string
      var kind='all'
      if payload!=nil && payload!=''
        kind=string.tolower(payload)
      end
      tasmota.resp_cmnd(json.dump({'MirtekRead':self.poll(kind)}))
    end)
    tasmota.add_cmd('MirtekStatus',def(cmd,idx,payload)
      import json
      tasmota.resp_cmnd(json.dump({'Mirtek':self.status()}))
    end)
    tasmota.add_cmd('MirtekPeriod',def(cmd,idx,payload)
      import json
      if payload!=nil && payload!=''
        var n=int(payload)
        if n==nil || n<0 || n>86400 raise 'value_error','period must be 0..86400 seconds' end
        self.period=n
        self.next_poll=tasmota.millis(n*1000)
      end
      tasmota.resp_cmnd(json.dump({'MirtekPeriod':self.period}))
    end)
    self.running=true
    if self.period>0 self.poll('all') end
  end
  def stop()
    self.running=false
    self.queue=[]
    self.pending=nil
    self.star.reset()
    tasmota.remove_fast_loop(self.fast)
    tasmota.remove_driver(self)
    for name:['MirtekRead','MirtekStatus','MirtekPeriod'] tasmota.remove_cmd(name) end
    self.radio.idle()
    self.radio.close()
  end
  def poll(kind)
    if !self.running return 'Stopped' end
    if self.pending!=nil || size(self.queue)>0 return 'Busy' end
    if kind=='all'
      self.queue=['energy','instant']
    elif kind=='energy' || kind=='5'
      self.queue=['energy']
    elif kind=='instant' || kind=='9'
      self.queue=['instant']
    else
      return 'Invalid: use Energy, Instant or All'
    end
    return 'Queued'
  end
  def begin()
    self.star.reset()
    self.capture=[]
    var cmd=5
    var source=0xFF09
    if self.pending=='instant' cmd=0x2B source=0xFFFF end
    self.deadline=tasmota.millis(self.timeout_ms)
    self.attempt+=1
    self.radio.send(self.star.request(self.address,self.pin,cmd,0,source))
  end
  def finish(ok,error)
    if ok
      self.counters['ok']+=1
      self.last_error=nil
    else
      self.counters['failed']+=1
      self.last_error=error
    end
    self.pending=nil
    self.attempt=0
    self.star.reset()
    self.gap=tasmota.millis(1000)
  end
  def accept(frame)
    var cmd=5
    var source=0xFF09
    if self.pending=='instant' cmd=0x2B source=0xFFFF end
    var values=self.star.decode(frame,self.address,cmd,0,source)
    self.samples[self.pending]=values
    self.received_at[self.pending]=tasmota.millis()
    self.last_frame=frame.tohex()
    self.finish(true,nil)
  end
  def loop()
    if !self.running return end
    try
      # Drain a bounded number of complete radio packets per loop.
      for i:0..7
        var packet=self.radio.receive()
        if packet==nil break end
        if self.pending==nil continue end
        var data=packet['data']
        if size(self.capture)<16
          self.capture.push({'ms':packet['time'],'hex':data.tohex(),'prefix':data[0],'rssi':packet['rssi'],'lqi':packet['lqi']})
        end
        if size(data)<2 continue end
        var frames=self.star.feed(data[1..size(data)-1])
        for frame:frames
          if self.pending==nil break end
          try
            self.accept(frame)
          except .. as e,m
            self.counters['rejected']+=1
            self.last_error=e+': '+str(m)
            # An error response is correlated before its status is interpreted.
            if e=='meter_error' self.finish(false,self.last_error) end
          end
        end
      end
      if self.pending!=nil && tasmota.time_reached(self.deadline)
        self.radio.recover()
        if self.attempt<2
          self.counters['retries']+=1
          self.begin()
        else
          self.finish(false,'response timeout or incomplete/invalid Star frame')
        end
      end
      if self.pending==nil && size(self.queue)>0 && tasmota.time_reached(self.gap)
        self.pending=self.queue[0]
        self.queue.remove(0)
        self.attempt=0
        self.begin()
      end
    except .. as e,m
      self.last_error=e+': '+str(m)
      try self.radio.recover() except .. end
      if self.pending!=nil self.finish(false,self.last_error) end
      self.gap=tasmota.millis(1000)
    end
  end
  def every_second()
    if self.period>0 && tasmota.time_reached(self.next_poll)
      if self.pending==nil && size(self.queue)==0
        self.poll('all')
        self.next_poll=tasmota.millis(self.period*1000)
      end
    end
  end
  def status()
    var age={}
    for key:self.received_at.keys()
      age[key]=((tasmota.millis()-self.received_at[key])&0x7FFFFFFF)/1000
    end
    return {'Running':self.running,'Frame':self.last_frame,'Address':self.address,'Period':self.period,'Pending':self.pending,'Queued':size(self.queue),'Attempts':self.attempt,'Error':self.last_error,'Data':self.samples,'AgeSeconds':age,'Counters':self.counters,'Radio':self.radio.stats,'CodecErrors':self.star.errors,'Fragments':self.capture}
  end
  def sensor_json()
    import json
    var status=self.status()
    var result=json.dump({'Address':self.address,'Busy':self.pending!=nil || size(self.queue)>0,'Error':self.last_error,'AgeSeconds':status['AgeSeconds']})
    result=result[0..size(result)-2]
    if self.samples.contains('energy')
      var energy=self.samples['energy']
      var fields=[]
      for key:energy.keys()
        var value=energy[key]
        # Energy strings are exact decimal representations from the u32 codec.
        # Emit them as JSON numbers without rounding through Berry float32.
        if type(value)=='string'
          fields.push(json.dump(key)+':'+value)
        else
          fields.push(json.dump(key)+':'+json.dump(value))
        end
      end
      result+=',"Energy":{'+fields.concat(',')+'}'
    end
    if self.samples.contains('instant')
      var d=self.samples['instant']
      result+=',"Instant":'+json.dump({'Power':d['P'],'ReactivePower':d['Q'],'Frequency':d['Freq'],'PowerFactor':d['Cos'],'Voltage':[d['V1'],d['V2'],d['V3']],'Current':[d['I1'],d['I2'],d['I3']],'KU':d['KU'],'KI':d['KI']})
    end
    return result+'}'
  end
  # Standard Tasmota sensor rows; rendering never sends a meter request.
  def web_sensor()
    import string
    var state='Waiting for data'
    if !self.running
      state='Stopped'
    elif self.pending!=nil || size(self.queue)>0
      state='Polling'
    elif self.last_error!=nil
      state='Error (see MirtekStatus)'
    elif self.samples.contains('energy') && self.samples.contains('instant')
      state='Ready'
    elif size(self.samples)>0
      state='Partial data'
    end
    self.web_row('Status',state)
    if self.samples.contains('energy')
      var e=self.samples['energy']
      # Preserve exact decimal strings, including values above signed u32.
      self.web_row('Total',e['Total']+' kWh')
      self.web_row('Tariff sum',e['TariffSum']+' kWh')
      for key:['T1','T2','T3','T4']
        self.web_row(key,e[key]+' kWh')
      end
      self.web_row('Energy age',str(((tasmota.millis()-self.received_at['energy'])&0x7FFFFFFF)/1000)+' s')
    end
    if self.samples.contains('instant')
      var d=self.samples['instant']
      self.web_row('Power',string.format('%.0f W',d['P']))
      self.web_row('Reactive power',string.format('%.0f var',d['Q']))
      self.web_row('Frequency',string.format('%.2f Hz',d['Freq']))
      self.web_row('Power factor',string.format('%.3f',d['Cos']))
      for phase:1..3
        var n=str(phase)
        self.web_row('Voltage L'+n,string.format('%.2f V',d['V'+n]))
        self.web_row('Current L'+n,string.format('%.3f A',d['I'+n]))
      end
      self.web_row('Instant age',str(((tasmota.millis()-self.received_at['instant'])&0x7FFFFFFF)/1000)+' s')
    end
  end
  def web_row(label,value)
    # Labels are fixed; values are formatted numbers or fixed status strings.
    # Do not inject raw exception text or configuration into HTML.
    tasmota.web_send('{s}Mirtek '+label+'{m}'+value+'{e}')
  end
  def json_append()
    tasmota.response_append(',"Mirtek":'+self.sensor_json())
  end
end
return Mirtek
