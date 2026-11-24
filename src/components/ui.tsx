import { forwardRef, type ComponentProps, type ReactNode, useEffect, useRef } from 'react';
import { Slot } from '@radix-ui/react-slot';
import * as LabelPrimitive from '@radix-ui/react-label';
import { clsx, type ClassValue } from 'clsx';
import { twMerge } from 'tailwind-merge';
export function cn(...values:ClassValue[]){return twMerge(clsx(values));}
export const Button=forwardRef<HTMLButtonElement,ComponentProps<'button'>&{asChild?:boolean;variant?:'outline'|'danger'}>(({asChild,variant,className,...props},ref)=>{const Comp=asChild?Slot:'button';return <Comp ref={ref} className={cn('btn',variant,className)} {...props}/>;});
Button.displayName='Button';
export const Label=LabelPrimitive.Root;
export function Notice({children,error=false}:{children:React.ReactNode;error?:boolean}){return <div role={error?'alert':'status'} className={cn('notice',error&&'error')}>{children}</div>;}
export function SuccessNotice({children,onDismiss,duration=1800}:{children:ReactNode;onDismiss:()=>void;duration?:number}){const dismiss=useRef(onDismiss);useEffect(()=>{dismiss.current=onDismiss;},[onDismiss]);useEffect(()=>{const timer=window.setTimeout(()=>dismiss.current(),duration);return()=>window.clearTimeout(timer);},[children,duration]);return <Notice>{children}</Notice>;}
