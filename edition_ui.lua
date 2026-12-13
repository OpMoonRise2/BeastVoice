-- Shared native Windower4 window. Palette/layout follow the approved Crystal UI.
-- Uses only the installed texts library and documented primitive/mouse APIs.
local texts = require('texts');
local UI = {};
local sequence = 0;
local palette = {
    window={250,17,20,27}, card={255,33,43,56}, edge={255,59,71,89},
    gold={255,240,186,110}, cyan={255,102,209,161}, ivory={255,230,237,247},
    muted={255,138,147,166}, track={255,35,43,59}, coral={255,224,144,122},
};
local function value(v, ...)
    if type(v)=='function' then return v(...); end
    return v;
end
local function finite(v) return type(v)=='number' and v==v and v>-math.huge and v<math.huge; end
local function clamp(v,lo,hi) return math.max(lo,math.min(hi,v)); end
local function inside(x,y,b) return x>=b.x and x<=b.x+b.w and y>=b.y and y<=b.y+b.h; end
local function option(item)
    if type(item)=='table' then return tostring(item.label or item.value or ''),item.value; end
    return tostring(item),item;
end
local function wrap_text(text, columns)
    local lines, line, count = {}, {}, 0;
    for char in tostring(text):gmatch('[%z\1-\127\194-\244][\128-\191]*') do
        if char=='\n' or count>=columns then
            lines[#lines+1]=table.concat(line);line={};count=0;
        end
        if char~='\n' then line[#line+1]=char;count=count+1;end
    end
    lines[#lines+1]=table.concat(line);return table.concat(lines,'\n'),#lines;
end
local keys={ [2]='1',[3]='2',[4]='3',[5]='4',[6]='5',[7]='6',[8]='7',[9]='8',[10]='9',[11]='0',
    [12]='-',[13]='=',[16]='q',[17]='w',[18]='e',[19]='r',[20]='t',[21]='y',[22]='u',[23]='i',[24]='o',[25]='p',
    [26]='[',[27]=']',[30]='a',[31]='s',[32]='d',[33]='f',[34]='g',[35]='h',[36]='j',[37]='k',[38]='l',
    [39]=';',[40]="'",[41]='`',[43]='\\',[44]='z',[45]='x',[46]='c',[47]='v',[48]='b',[49]='n',[50]='m',
    [51]=',',[52]='.',[53]='/',[57]=' ' };
local shifted={['1']='!',['2']='@',['3']='#',['4']='$',['5']='%',['6']='^',['7']='&',['8']='*',['9']='(',['0']=')',
    ['-']='_',['=']='+',['[']='{',[']']='}',[';']=':',["'"]='"',['`']='~',['\\']='|',[',']='<',['.']='>',['/']='?'};
function UI.new(spec)
    assert(type(spec)=='table' and spec.pages,'window pages required');
    sequence=sequence+1;
    local self={spec=spec,visible=false,destroyed=false,page=1,offset=0,nav_offset=0,x=80,y=80,
        rectangles={},rectangle_values={},labels={},label_values={},label_properties={},hits={},serial=sequence,width=700,height=560};
    local prefix=(_addon and _addon.name or 'edition')..'_window_'..sequence..'_';
    local rect_used,text_used=0,0;
    local function rect(x,y,w,h,color)
        rect_used=rect_used+1;
        local id=self.rectangles[rect_used];
        if not id then id=prefix..rect_used;windower.prim.create(id);self.rectangles[rect_used]=id;end
        local old=self.rectangle_values[rect_used] or {};
        if old.x~=x or old.y~=y then windower.prim.set_position(id,x,y);old.x=x;old.y=y;end
        if old.w~=w or old.h~=h then windower.prim.set_size(id,w,h);old.w=w;old.h=h;end
        if old.color~=color then windower.prim.set_color(id,unpack(color));old.color=color;end
        if not old.visible then windower.prim.set_visibility(id,true);old.visible=true;end
        self.rectangle_values[rect_used]=old;
    end
    local function label(text,x,y,size,color,width)
        text_used=text_used+1;
        local t=self.labels[text_used];
        if not t then
            t=texts.new('',{flags={draggable=false},bg={visible=false},padding=0,
                text={font='Segoe UI',size=12}});
            self.labels[text_used]=t;
        end
        -- Native extents update asynchronously. Never clear/re-measure the same
        -- text repeatedly per frame: that caused visible oscillation and flicker.
        local str=tostring(text or '');
        if width and width>0 and not str:find('\n',1,true) then
            local limit=math.max(0,math.floor(width/(size*0.68)));
            local chars={};for char in str:gmatch('[%z\1-\127\194-\244][\128-\191]*') do chars[#chars+1]=char;end
            if #chars>limit then
                local out={};for i=1,math.max(0,limit-3)do out[#out+1]=chars[i];end
                str=table.concat(out)..(limit>=3 and '...' or '');
            end
        end
        local old=self.label_properties[text_used] or {};
        if self.label_values[text_used]~=str then
            -- Japanese kana, CJK ideographs and full-width forms need a primary
            -- Japanese face. Recycled rows must switch back for English text.
            local jp=str:find('[\227-\233][\128-\191][\128-\191]') or str:find('\239[\188-\190][\128-\191]');
            local family=jp and 'Yu Gothic Medium' or 'Segoe UI';
            if old.family~=family then t:font(family);old.family=family;end
            t:text(str);self.label_values[text_used]=str;
        end
        if old.x~=x or old.y~=y then t:pos(x,y);old.x=x;old.y=y;end
        if old.size~=size then t:size(size);old.size=size;end
        if old.color~=color then t:color(color[2],color[3],color[4]);t:alpha(color[1]);old.color=color;end
        if not old.visible then t:show();old.visible=true;end
        self.label_properties[text_used]=old;
    end
    local function hide()
        for i,id in ipairs(self.rectangles) do windower.prim.set_visibility(id,false);if self.rectangle_values[i] then self.rectangle_values[i].visible=false;end;end
        for i,t in ipairs(self.labels) do t:hide();if self.label_properties[i] then self.label_properties[i].visible=false;end;end
        self.hits={};self.dropdown=nil;self.bounds=nil;self.drag=nil;self.resize=nil;self.slider=nil;self.pressed=nil;self.focus=nil;self.focus_key=nil;
        self.pending_scale=nil;self.background_pressed=nil;self.button_capture={};
    end
    local function hit(kind,x,y,w,h,fields)
        local b=fields or {};b.kind=kind;b.x=x;b.y=y;b.w=w;b.h=h;
        self.hits[#self.hits+1]=b;return b;
    end
    local function slider_value(b,x)
        local c=b.control;local lo,hi=c.min or 0,c.max or 100;
        local step=c.step or 1;local n=lo+clamp((x-b.x)/b.w,0,1)*(hi-lo);
        if step>0 then n=lo+math.floor((n-lo)/step+0.5)*step;end
        n=clamp(n,lo,hi);
        if not c.get or value(c.get)~=n then c.set(n);end
    end
    function self:show(on)
        if self.destroyed then return;end
        if on==nil then on=true;end
        self.visible=on==true;
        if not self.visible then hide();end
    end
    function self:toggle() self:show(not self.visible);end
    function self:update()
        if self.destroyed or not self.visible then return;end
        local scale=spec.scale and tonumber(value(spec.scale.get)) or 100;
        if not finite(scale) then scale=100;end
        local s=clamp(scale,80,200)/100;
        local screen=windower.get_windower_settings();
        local sw,sh=screen.ui_x_res or 1280,screen.ui_y_res or 720;
        if spec.size and not self.resize then
            local width,height=spec.size.get();
            if finite(width) then self.width=clamp(width,620,1200);end
            if finite(height) then self.height=clamp(height,460,1000);end
        end
        self.max_width=(sw-16)/s;self.max_height=(sh-16)/s;
        self.width=clamp(self.width,math.min(620,self.max_width),self.max_width);
        self.height=clamp(self.height,math.min(460,self.max_height),self.max_height);
        local w=math.min(self.width*s,sw-16);local h=math.min(self.height*s,sh-16);self.scale=s;
        if spec.position and not self.drag then
            local x,y=value(spec.position.get);
            if type(x)=='table' then x,y=x.x or x[1],x.y or x[2];end
            if finite(x) then self.x=x;end;if finite(y) then self.y=y;end
        end
        self.x=clamp(self.x,8,math.max(8,sw-w-8));self.y=clamp(self.y,8,math.max(8,sh-h-8));
        local x,y=self.x,self.y;self.bounds={x=x,y=y,w=w,h=h};
        local header=(spec.description and 82 or 48)*s;local footer=58*s;local nav=math.min(166*s,w*0.29);
        local font=math.floor(12*s+0.5);local row=38*s;
        rect_used,text_used=0,0;self.hits={};
        rect(x,y,w,h,palette.window);rect(x,y,w,2*s,palette.gold);
        label(spec.title or 'Addon',x+16*s,y+10*s,math.floor(17*s),palette.ivory);

        label('X',x+w-28*s,y+10*s,font,palette.gold);
        if spec.description then label(value(spec.description),x+16*s,y+43*s,font,palette.muted,w-32*s);end
        hit('close',x+w-36*s,y+5*s,32*s,30*s);
        hit('drag',x,y,w-42*s,header);
        rect(x+nav,y+header,1*s,h-header-footer,palette.edge);
        local pages=value(spec.pages) or {};
        self.page=clamp(self.page,1,math.max(1,#pages));
        local usable=h-header-footer-16*s;
        local nav_rows=math.max(1,math.floor((usable-66*s)/(30*s)));
        self.nav_offset=clamp(self.nav_offset,0,math.max(0,#pages-nav_rows));
        for i=self.nav_offset+1,math.min(#pages,self.nav_offset+nav_rows) do
            local py=y+header+8*s+(i-self.nav_offset-1)*30*s;
            if i==self.page then rect(x+8*s,py,nav-16*s,27*s,palette.card);end
            label(value(pages[i].name) or tostring(i),x+16*s,py+4*s,font,i==self.page and palette.cyan or palette.ivory,nav-30*s);
            hit('page',x+8*s,py,nav-16*s,28*s,{index=i});
        end
        if #pages>nav_rows then
            label('^ / v  Scroll pages',x+12*s,y+h-footer-64*s,math.floor(9*s),palette.muted);
        end
        if spec.scale and spec.scale.set then
            local py=y+h-footer-52*s;
            label('Text size: '..math.floor(scale)..'%',x+14*s,py,font,palette.ivory);
            for i,item in ipairs({{'-',-10},{'+',10}})do
                local bx=x+14*s+(i-1)*62*s;
                rect(bx,py+23*s,54*s,25*s,palette.card);
                label(item[1],bx+22*s,py+26*s,font,palette.gold);
                local change=item[2];
                hit('button',bx,py+23*s,54*s,25*s,{control={label='Text size '..item[1],action=function()
                    spec.scale.set(clamp((tonumber(value(spec.scale.get)) or 100) + change,80,200));
                end}});
            end
        end
        local page=pages[self.page] or {};local controls=value(page.controls) or {};
        local cx,cw=x+nav+16*s,w-nav-32*s;
        local layout={};
        for i,c in ipairs(controls)do
            local height=row;local text=value(c.label) or '';
            if c.kind=='text' then
                local current=value(c.get);
                text=text~='' and (text..(current~=nil and ': '..tostring(current) or '')) or tostring(current or '');
                local lines;text,lines=wrap_text(text,math.max(8,math.floor(cw/(font*0.68))));
                height=math.max(row,lines*(font+4*s)+12*s);
            end
            layout[i]={text=text,height=height};
        end
        self.offset=clamp(self.offset,0,math.max(0,#controls-1));
        local used,rows=0,0;
        for i=self.offset+1,#controls do
            if rows>0 and used+layout[i].height>usable then break;end
            used=used+layout[i].height;rows=rows+1;
        end
        self.visible_rows=math.max(1,rows);self.control_count=#controls;self.nav_width=nav;
        local focus_rendered=false;
        local cy=y+header+8*s;
        for i=self.offset+1,math.min(#controls,self.offset+rows) do
            local c=controls[i];
            local kind=c.kind or 'text';local text=value(c.label) or '';
            local current=value(c.get);
            if kind=='section' then
                label(text,cx,cy+6*s,font,palette.gold,cw);rect(cx,cy+29*s,cw,1*s,palette.edge);
            elseif kind=='text' then
                label(layout[i].text,cx,cy+6*s,font,palette.muted,cw);
            elseif kind=='button' then
                rect(cx,cy,cw,row-6*s,palette.card);label(text,cx+9*s,cy+6*s,font,palette.gold,cw-18*s);
                hit('button',cx,cy,cw,row-6*s,{control=c});
            elseif kind=='slider' then
                local lo,hi=c.min or 0,c.max or 100;
                local n=tonumber(current);if not finite(n) then n=lo;end
                label(text..'  '..string.format('%g',n),cx,cy,font,palette.ivory);
                local by=cy+25*s;rect(cx,by,cw,5*s,palette.track);
                rect(cx,by,cw*(hi>lo and clamp((n-lo)/(hi-lo),0,1) or 0),5*s,palette.cyan);
                if c.set and hi>lo then hit('slider',cx,by-5*s,cw,15*s,{control=c});end
            elseif kind=='input' then
                local key=tostring(self.page)..':'..tostring(c.id or (text..':'..i));
                if self.focus_key==key then self.focus=c;focus_rendered=true;end
                rect(cx,cy,cw,row-6*s,palette.card);
                label(text..': '..tostring(current or '')..(self.focus==c and '|' or ''),cx+8*s,cy+6*s,font,palette.cyan,cw-16*s);
                if c.set then hit('input',cx,cy,cw,row-6*s,{control=c,key=key});end
            else
                rect(cx,cy,cw,row-6*s,palette.card);
                local shown;
                if kind=='toggle' then shown=current and '[x] Enabled' or '[ ] Disabled';
                elseif kind=='choice' then
                    shown=tostring(current or '');
                    for _,item in ipairs(value(c.options) or {}) do local l,v=option(item);if v==current then shown=l;break;end;end
                else shown=tostring(current or '');end
                label(text,cx+8*s,cy+6*s,font,palette.ivory,cw*0.54-8*s);
                label(shown,cx+cw*0.58,cy+6*s,font,current==false and palette.muted or palette.cyan,cw*0.42-8*s);
                if c.set then hit(kind,cx,cy,cw,row-6*s,{control=c});end
            end
            cy=cy+layout[i].height;
        end
        if self.focus and not focus_rendered then self.focus=nil;self.focus_key=nil;end
        local fy=y+h-footer;rect(x,fy,w,1*s,palette.edge);
        if spec.save then
            rect(x+nav+16*s,fy+9*s,140*s,30*s,palette.card);
            label('Save Settings',x+nav+26*s,fy+14*s,font,palette.gold);
            hit('button',x+nav+16*s,fy+9*s,140*s,30*s,{control={action=spec.save}});
        else
            label(string.format('%s   %d-%d / %d',value(page.name) or '',math.min(#controls,self.offset+1),math.min(#controls,self.offset+rows),#controls),x+nav+16*s,fy+13*s,font,palette.muted);
        end
        hit('prev',x+w-84*s,fy+5*s,36*s,32*s);hit('next',x+w-44*s,fy+5*s,36*s,32*s);
        label('<',x+w-72*s,fy+11*s,font,palette.gold);label('>',x+w-32*s,fy+11*s,font,palette.gold);
        if self.dropdown then
            local d=self.dropdown;local options=value(d.control.options) or {};
            local dh=math.min(#options*30*s,h-header-footer);
            local dy=math.min(d.y,y+h-footer-dh);
            -- Windower text can render above every primitive. Hide covered
            -- row labels explicitly before drawing dropdown labels.
            for i=1,text_used do
                local prop=self.label_properties[i];
                if prop and prop.visible and prop.x>=d.x and prop.x<d.x+d.w and prop.y>=dy-font and prop.y<dy+dh then
                    self.labels[i]:hide();prop.visible=false;
                end
            end
            rect(d.x,dy,d.w,dh,palette.window);
            d.rows=math.max(1,math.floor(dh/(30*s)));d.offset=clamp(d.offset or 0,0,math.max(0,#options-d.rows));
            for i=d.offset+1,math.min(#options,d.offset+d.rows)do
                local name,selected=option(options[i]);local cy=dy+(i-d.offset-1)*30*s;
                rect(d.x+1,cy+1,d.w-2,28*s,palette.card);
                label((value(d.control.get)==selected and '[x] ' or '')..name,d.x+8*s,cy+5*s,font,palette.ivory,d.w-16*s);
                hit('choiceitem',d.x,cy,d.w,30*s,{control=d.control,selected=selected});
            end
        end
        rect(x+w-70*s,y+h-22*s,68*s,20*s,palette.card);
        label('Resize //',x+w-65*s,y+h-20*s,math.floor(9*s),palette.gold);
        hit('resize',x+w-70*s,y+h-22*s,70*s,22*s);
        for i=rect_used+1,#self.rectangles do
            if self.rectangle_values[i].visible then windower.prim.set_visibility(self.rectangles[i],false);self.rectangle_values[i].visible=false;end
        end
        for i=text_used+1,#self.labels do
            if self.label_properties[i].visible then self.labels[i]:hide();self.label_properties[i].visible=false;end
        end
    end
    local function handle_mouse(kind,x,y,delta,blocked)
        kind=kind%256;blocked=blocked==true or (type(blocked)=='number' and blocked~=0);
        if self.destroyed or not self.visible then return;end
        if blocked then
            if kind==2 then self.drag=nil;self.resize=nil;self.slider=nil;self.pressed=nil;self.pending_scale=nil;self.background_pressed=nil;end
            if kind==5 or kind==8 then self.button_capture={};end
            return;
        end
        if kind==0 then
            if self.resize then
                self.width=clamp((x-self.x)/self.scale,math.min(620,self.max_width),math.min(1200,self.max_width));
                self.height=clamp((y-self.y)/self.scale,math.min(460,self.max_height),math.min(1000,self.max_height));
                self:update();return true;
            end
            if self.drag then self.x=x-self.drag.x;self.y=y-self.drag.y;self:update();return true;end
            if self.slider then slider_value(self.slider,x);self:update();return true;end
            if self.pressed or self.background_pressed or (self.button_capture and next(self.button_capture)) then return true;end
            if self.bounds and inside(x,y,self.bounds) then return true;end
        elseif kind==2 then
            if self.resize then
                self.resize=nil;
                if spec.size and spec.size.set then spec.size.set(self.width,self.height);end
                self:update();return true;
            end
            if self.drag then
                self.drag=nil;if spec.position and spec.position.set then spec.position.set(self.x,self.y);end
                self:update();return true;
            end
            if self.slider then
                if self.slider.control.commit then self.slider.control.commit();end
                self.slider=nil;self:update();return true;
            end
            if self.background_pressed then self.background_pressed=nil;return true;end
            local b=self.pressed;self.pressed=nil;
            if b then
                if inside(x,y,b) then
                    local c=b.control;
                    if b.kind=='close' then self:show(false);if spec.on_close then spec.on_close();end
                    elseif b.kind=='page' then self.page=b.index;self.offset=0;self.focus=nil;self.focus_key=nil;
                    elseif b.kind=='prev' then self.offset=math.max(0,self.offset-self.visible_rows);self.focus=nil;self.focus_key=nil;
                    elseif b.kind=='next' then self.offset=math.min(math.max(0,self.control_count-self.visible_rows),self.offset+self.visible_rows);self.focus=nil;self.focus_key=nil;
                    elseif b.kind=='toggle' then c.set(not value(c.get));
                    elseif b.kind=='button' and c.action then c.action();
                    elseif b.kind=='input' then self.focus=c;self.focus_key=b.key;
                    elseif b.kind=='choiceitem' then c.set(b.selected);self.dropdown=nil;
                    elseif b.kind=='choice' then
                        self.dropdown=self.dropdown and nil or {control=c,x=b.x,y=b.y+b.h,w=b.w,offset=0};
                        -- Selection happens in an explicit dropdown, as in Ashita.

                    end
                end
                self:update();return true;
            end
        elseif kind==1 or kind==3 then
            self.focus=nil;self.focus_key=nil;
            for i=#self.hits,1,-1 do
                local b=self.hits[i];if inside(x,y,b) then
                    if b.kind~='choiceitem' and b.kind~='choice' then self.dropdown=nil;end
                    if b.kind=='resize' then self.resize=true;
                    elseif b.kind=='drag' then self.drag={x=x-self.x,y=y-self.y};
                    elseif b.kind=='slider' then self.slider=b;slider_value(b,x);
                    else self.pressed=b;end
                    self:update();return true;
                end
            end
            self.dropdown=nil;
            if self.bounds and inside(x,y,self.bounds) then self.background_pressed=true;return true;end
            self:update();
        elseif kind==4 or kind==7 or kind==6 or kind==9 then
            if self.bounds and inside(x,y,self.bounds) then
                self.button_capture=self.button_capture or {};self.button_capture[(kind==4 or kind==6) and 4 or 7]=true;
                return true;
            end
        elseif kind==5 or kind==8 then
            local key=kind==5 and 4 or 7;
            if self.button_capture and self.button_capture[key] then self.button_capture[key]=nil;return true;end
        elseif kind==10 and self.bounds and inside(x,y,self.bounds) then
            self.focus=nil;self.focus_key=nil;
            local direction=delta>0 and -1 or 1;
            if self.dropdown then
                local d=self.dropdown;local n=#(value(d.control.options) or {});
                d.offset=clamp((d.offset or 0)+direction,0,math.max(0,n-(d.rows or 1)));self:update();return true;
            end
            if x<self.x+self.nav_width then self.nav_offset=self.nav_offset+direction;
            else self.offset=self.offset+direction;end
            self:update();return true;
        end
    end
    local route_pointer=require('edition_pointer');
    local held={};
    local mouse=windower.register_event('mouse',function(kind,x,y,delta,blocked)
        kind=kind%256;
        local over=self.visible and not self.destroyed and self.bounds and inside(x,y,self.bounds);
        local consume,prior=route_pointer(held,kind,over,blocked);
        local ok,result=pcall(handle_mouse,kind,x,y,delta,blocked);
        if not ok then
            if self.last_error~=result then pcall(windower.add_to_chat,167,tostring(result));end
            self.last_error=result;
        end
        if prior or consume or (ok and result) then return true;end
    end);
    local keyboard=windower.register_event('keyboard',function(dik,pressed,flags,blocked)
        if dik==1 and pressed and self.visible and self.dropdown then self.dropdown=nil;self.key_owner=self.key_owner or {};self.key_owner[dik]='ui';self:update();return true;end
        if dik==42 or dik==54 then
            self.shift_keys=self.shift_keys or {};self.shift_keys[dik]=pressed;
            self.shift=self.shift_keys[42] or self.shift_keys[54];
        end
        self.key_owner=self.key_owner or {};
        local owner=self.key_owner[dik];
        if not pressed then self.key_owner[dik]=nil;if owner=='ui' then return true;end;return;end
        local editing=not self.destroyed and self.visible and self.focus and not blocked;
        if owner==nil then owner=editing and 'ui' or 'game';self.key_owner[dik]=owner;end
        if blocked or owner~='ui' then return;end
        if not editing then return true;end
        local c=self.focus;local str=tostring(value(c.get) or '');
        if dik==1 or dik==28 then self.focus=nil;self.focus_key=nil;
        elseif dik==14 then c.set(str:match('^(.*)[%z\1-\127\194-\244][\128-\191]*$') or '');
        elseif keys[dik] then
            local char=keys[dik];if self.shift then char=shifted[char] or char:upper();end
            if #str+#char<=(c.max_length or 128) then c.set(str..char);end
        end
        self:update();return true;
    end);
    function self:destroy()
        if self.destroyed then return;end
        hide();self.destroyed=true;
        if mouse then windower.unregister_event(mouse);end
        if keyboard then windower.unregister_event(keyboard);end
        for _,id in ipairs(self.rectangles) do windower.prim.delete(id);end
        for _,t in ipairs(self.labels) do t:destroy();end
        self.rectangles={};self.labels={};
    end
    return self;
end
return UI;
