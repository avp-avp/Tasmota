# Star protocol codec. Independent of GPIO, SPI, MQTT and Tasmota.
class MirtekStar
  var frame, escaped, wire_size, errors
  def init()
    self.errors=0
    self.reset()
  end
  def reset()
    self.frame=bytes()
    self.escaped=false
    self.wire_size=0
  end
  def crc(data)
    if size(data)==0 return 0 end
    var crc=0
    for index:0..size(data)-1
      var value=data[index]
      crc=crc^value
      for i:0..7
        var polynomial=0
        if crc&0x80 polynomial=0xA9 end
        crc=((crc<<1)^polynomial)&255
      end
    end
    return crc
  end
  def encode(frame)
    if size(frame)<15 || size(frame)!=15+(frame[2]&31)
      raise 'value_error','invalid Star frame size'
    end
    var wire=bytes('7355')
    for i:2..size(frame)-2
      var v=frame[i]
      if v==0x55
        wire+=bytes('7311')
      elif v==0x73
        wire+=bytes('7322')
      else
        wire.add(v)
      end
    end
    wire.add(0x55)
    return wire
  end
  def request(address,pin,command,argument,source)
    if address<0 || address>=0xFFFF || size(pin)!=4
      raise 'value_error','invalid meter address or PIN'
    end
    var f=bytes('73552100')
    f.add(address&255)
    f.add((address>>8)&255)
    f.add(source&255)
    f.add((source>>8)&255)
    f.add(command)
    f+=pin
    f.add(argument)
    f.add(self.crc(f[2..size(f)-1]))
    f.add(0x55)
    var wire=self.encode(f)
    if size(wire)>59 raise 'value_error','Star request exceeds radio packet' end
    var payload=bytes()
    payload.add(size(wire))
    payload+=wire
    return payload
  end
  def validate(frame)
    var n=size(frame)
    if n<15 || frame[0]!=0x73 || frame[1]!=0x55 || frame[n-1]!=0x55
      raise 'value_error','invalid Star delimiters'
    end
    if (frame[2]&0xE0)!=0 || frame[3]!=0 || n!=15+(frame[2]&31)
      raise 'value_error','unsupported Star header or length'
    end
    if self.crc(frame[2..n-3])!=frame[n-2]
      raise 'value_error','Star CRC mismatch'
    end
    return frame
  end
  def feed(data)
    var ready=[]
    if size(data)==0 return ready end
    for index:0..size(data)-1
      var v=data[index]
      if size(self.frame)==0
        if v==0x73 self.frame.add(v) end
        continue
      end
      if size(self.frame)==1
        if v==0x55
          self.frame.add(v)
          self.wire_size=2
        elif v!=0x73
          self.reset()
        end
        continue
      end
      # Keep a new start marker even if the truncated frame hit its size limit.
      if self.escaped && v==0x55
        self.errors+=1
        self.frame=bytes('7355')
        self.wire_size=2
        self.escaped=false
        continue
      end
      self.wire_size+=1
      if self.wire_size>89
        self.errors+=1
        self.reset()
        if v==0x73 self.frame.add(v) end
        continue
      end
      if self.escaped
        self.escaped=false
        if v==0x11
          self.frame.add(0x55)
        elif v==0x22
          self.frame.add(0x73)
        else
          self.errors+=1
          self.reset()
          if v==0x73 self.frame.add(v) end
        end
      elif v==0x73
        self.escaped=true
      elif v==0x55
        self.frame.add(v)
        try
          ready.push(self.validate(self.frame))
        except .. as e,m
          self.errors+=1
        end
        self.reset()
      else
        self.frame.add(v)
      end
      if size(self.frame)>45
        self.errors+=1
        self.reset()
      end
    end
    return ready
  end
  def u16(f,p)
    return f[p]|(f[p+1]<<8)
  end
  def u24(f,p)
    return f[p]|(f[p+1]<<8)|(f[p+2]<<16)
  end
  # Decimal conversion of unsigned u32 without signed overflow/float rounding.
  def decimal32(f,p,places)
    var digits=[f[p+3],f[p+2],f[p+1],f[p]]
    var text=''
    var nonzero=true
    while nonzero
      var remainder=0
      nonzero=false
      for i:0..3
        var value=remainder*256+digits[i]
        digits[i]=value/10
        remainder=value%10
        if digits[i]!=0 nonzero=true end
      end
      text=str(remainder)+text
    end
    while size(text)<=places text='0'+text end
    if places>0 text=text[0..size(text)-places-1]+'.'+text[size(text)-places..size(text)-1] end
    return text
  end
  def decode(f,address,command,argument,source)
    self.validate(f)
    if self.u16(f,4)!=source || self.u16(f,6)!=address || f[8]!=command
      raise 'value_error','Star response does not match request'
    end
    if f[12]!=0 raise 'meter_error',str(f[12]) end
    if size(f)!=45 || f[13]!=argument
      raise 'value_error','unsupported Star payload length or group'
    end
    if command==0x05
      var places=f[14]&3
      return {'Total':self.decimal32(f,19,places),'TariffSum':self.decimal32(f,23,places),'T1':self.decimal32(f,27,places),'T2':self.decimal32(f,31,places),'T3':self.decimal32(f,35,places),'T4':self.decimal32(f,39,places),'Decimals':places,'KU':self.u16(f,15),'KI':self.u16(f,17)}
    elif command==0x2B
      var cos=self.u16(f,26)
      var factor=real(cos&0x7FFF)/1000
      if cos&0x8000 factor=-factor end
      return {'P':real(self.u24(f,18)),'Q':real(self.u24(f,21)),'Freq':real(self.u16(f,24))/100,'Cos':factor,'V1':real(self.u16(f,28))/100,'V2':real(self.u16(f,30))/100,'V3':real(self.u16(f,32))/100,'I1':real(self.u24(f,34))/1000,'I2':real(self.u24(f,37))/1000,'I3':real(self.u24(f,40))/1000,'KU':self.u16(f,14),'KI':self.u16(f,16)}
    end
    raise 'value_error','unsupported Star command'
  end
end
return MirtekStar
