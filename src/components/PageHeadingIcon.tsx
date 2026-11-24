import type {ReactNode} from 'react';

export default function PageHeadingIcon({children}:{children:ReactNode}){
 return <span className="page-heading-icon" aria-hidden="true">{children}</span>;
}
