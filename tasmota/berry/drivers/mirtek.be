# Read-only Mirtek Star gateway. One outstanding transaction, bounded retries.
class Mirtek
  var radio, star, address, pin, period, next_poll, gap, queue, pending
  var deadline, attempt, errors, samples, age_seconds, age_tick, counters
  var fast, running, timeout_ms
  def init(options)
    import cc1101
    import mirtek_star
    self.address=options.find('address')
    if type(self.address)!='int' || self.address<0 || self.address>=0xFFFF
      raise 'value_error','address must be an integer from 0 to 65534'
    end
    var pin=options.find('pin','00000000')
    if type(pin)!='string' || size(pin)!=8 || !self.valid_digits(pin,'0123456789abcdefABCDEF')
      raise 'value_error','PIN must contain eight hex digits'
    end
    self.pin=bytes(pin)
    self.period=options.find('period',600)
    if type(self.period)!='int' || self.period<0 || self.period>86400 raise 'value_error','invalid poll period' end
    self.timeout_ms=options.find('timeout_ms',2000)
    if type(self.timeout_ms)!='int' || self.timeout_ms<100 || self.timeout_ms>10000 raise 'value_error','invalid response timeout' end
    self.star=mirtek_star()
    self.queue=[]
    self.pending=nil
    self.attempt=0
    self.errors={}
    self.samples={}
    self.age_seconds={}
    self.age_tick={}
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
        if !self.valid_digits(payload,'0123456789')
          tasmota.resp_cmnd_failed()
          return
        end
        var n=int(payload)
        if n>86400 tasmota.resp_cmnd_failed() return end
        self.period=n
        self.next_poll=tasmota.millis(n*1000)
      end
      tasmota.resp_cmnd(json.dump({'MirtekPeriod':self.period}))
    end)
    self.running=true
    if self.period>0 self.poll('all') end
  end
  def valid_digits(value,alphabet)
    import string
    for i:0..size(value)-1
      if string.find(alphabet,value[i])<0 return false end
    end
    return true
  end
  def stop()
    if !self.running return end
    self.running=false
    self.queue=[]
    self.pending=nil
    self.star.reset()
    tasmota.remove_fast_loop(self.fast)
    tasmota.remove_driver(self)
    for name:['MirtekRead','MirtekStatus','MirtekPeriod'] tasmota.remove_cmd(name) end
    try
      self.radio.idle()
    except .. as e,m
      self.radio.close()
      raise e,m
    end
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
    var cmd=5
    var source=0xFF09
    if self.pending=='instant' cmd=0x2B source=0xFFFF end
    self.attempt+=1
    self.radio.send(self.star.request(self.address,self.pin,cmd,0,source))
    self.deadline=tasmota.millis(self.timeout_ms)
  end
  def finish(ok,error)
    if ok
      self.counters['ok']+=1
      self.errors.remove(self.pending)
    else
      self.counters['failed']+=1
      self.errors[self.pending]=error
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
    self.age_seconds[self.pending]=0
    self.age_tick[self.pending]=tasmota.millis()
    self.finish(true,nil)
  end
  def loop()
    if !self.running return end
    try
      # Drain replies only while a request is pending.
      for i:0..7
        if self.pending==nil break end
        var data=self.radio.receive()
        if data==nil break end
        if size(data)<2 continue end
        var frames=self.star.feed(data[1..size(data)-1])
        for frame:frames
          if self.pending==nil break end
          try
            self.accept(frame)
          except .. as e,m
            self.counters['rejected']+=1
            # An error response is correlated before its status is interpreted.
            if e=='meter_error' self.finish(false,e+': '+str(m)) end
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
      try self.radio.recover() except .. end
      if self.pending!=nil self.finish(false,e+': '+str(m)) end
      self.gap=tasmota.millis(1000)
    end
  end
  def every_second()
    # Convert short millis deltas to seconds and preserve the subsecond remainder.
    var now=tasmota.millis()
    for key:self.age_tick.keys()
      var elapsed=((now-self.age_tick[key])&0x7FFFFFFF)/1000
      self.age_tick[key]+=elapsed*1000
      if self.age_seconds[key]>0x7FFFFFFF-elapsed
        self.age_seconds[key]=0x7FFFFFFF
      else
        self.age_seconds[key]+=elapsed
      end
    end
    if self.period>0 && tasmota.time_reached(self.next_poll)
      if self.pending==nil && size(self.queue)==0
        self.poll('all')
        self.next_poll=tasmota.millis(self.period*1000)
      end
    end
  end
  def error_text()
    if size(self.errors)==0 return nil end
    var messages=[]
    for key:self.errors.keys() messages.push(key+': '+self.errors[key]) end
    return messages.concat(', ')
  end
  def status()
    return {'Running':self.running,'Address':self.address,'Period':self.period,'Pending':self.pending,'Queued':size(self.queue),'Attempts':self.attempt,'Error':self.error_text(),'Data':self.samples,'AgeSeconds':self.age_seconds,'Counters':self.counters,'Radio':self.radio.stats,'CodecErrors':self.star.errors}
  end
  def sensor_json()
    import json
    var result=json.dump({'Address':self.address,'Busy':self.pending!=nil || size(self.queue)>0,'Error':self.error_text(),'AgeSeconds':self.age_seconds})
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
    elif size(self.errors)>0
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
      for key:['T1','T2']
        self.web_row(key,e[key]+' kWh')
      end
      self.web_row('Energy age',str(self.age_seconds['energy'])+' s')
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
        self.web_row('Power L'+n,string.format('%.2f VA',d['V'+n]*d['I'+n]))
      end
      self.web_row('Instant age',str(self.age_seconds['instant'])+' s')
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
