import React from 'react'
import * as RadioGroup from '@radix-ui/react-radio-group'
import * as Switch from '@radix-ui/react-switch'
import {House} from 'lucide-react'

// One tab stop per group. Radix handles selection with the arrow keys and
// exposes the checked option to assistive technology, even in compact layouts.
export function Choice({items,label,selected,select}) {
  return <RadioGroup.Root className="choice" aria-label={label} orientation="horizontal"
    value={String(selected)} onValueChange={key=>select(items.find(([value])=>String(value)===key)[0])}>
    {items.map(([value,Icon,caption])=>
      <RadioGroup.Item key={String(value)} value={String(value)} aria-label={caption}>
        <Icon aria-hidden/>{caption}
      </RadioGroup.Item>
    )}
  </RadioGroup.Root>
}

export function Layer({Icon,label,checked,disabled,onChange}) {
  return <Switch.Root className="layer" checked={checked} disabled={disabled}
    onCheckedChange={onChange} aria-label={label} title={label}>
    <Icon aria-hidden/><span className="caption">{label}</span>
    <span className="track" aria-hidden><Switch.Thumb/></span>
  </Switch.Root>
}

export const Mark = House
