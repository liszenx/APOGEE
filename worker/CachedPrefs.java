import java.util.*;
import java.util.concurrent.ConcurrentHashMap;
import java.util.prefs.*;

/**
 * OpenRocket keeps its preferences in the Windows registry and reads dozens of them each time a design or a simulation
 * object is made. Every live edit and every Monte Carlo flight makes those objects, so the reads dominated both.
 * This node reads each value from the registry once and answers from memory after that; writes still go through.
 */
final class CachedPrefs extends AbstractPreferences {
    private final Preferences real;
    private final Map<String,Optional<String>> values=new ConcurrentHashMap<>();
    CachedPrefs(CachedPrefs parent,String name,Preferences real){super(parent,name);this.real=real;}
    @Override public String get(String key,String fallback){return values.computeIfAbsent(key,k->Optional.ofNullable(real.get(k,null))).orElse(fallback);}
    @Override public void put(String key,String value){real.put(key,value);values.put(key,Optional.of(value));}
    @Override public void remove(String key){real.remove(key);values.put(key,Optional.empty());}
    @Override protected void putSpi(String k,String v){real.put(k,v);}
    @Override protected String getSpi(String k){return real.get(k,null);}
    @Override protected void removeSpi(String k){real.remove(k);}
    @Override protected void removeNodeSpi() throws BackingStoreException {real.removeNode();}
    @Override protected String[] keysSpi() throws BackingStoreException {return real.keys();}
    @Override protected String[] childrenNamesSpi() throws BackingStoreException {return real.childrenNames();}
    @Override protected AbstractPreferences childSpi(String name){return new CachedPrefs(this,name,real.node(name));}
    @Override protected void syncSpi() throws BackingStoreException {real.sync();}
    @Override protected void flushSpi() throws BackingStoreException {real.flush();}

    /** Puts the cache in front of OpenRocket's own node. If its internals ever change, everything still works, only slower. */
    static boolean install(){
        try{
            var prefs=info.openrocket.core.startup.Application.getPreferences();
            if(prefs!=info.openrocket.core.startup.Application.getPreferences())return false;
            var field=prefs.getClass().getDeclaredField("NODE");
            field.setAccessible(true);
            field.set(prefs,new CachedPrefs(null,"",(Preferences)field.get(prefs)));
            return true;
        }catch(ReflectiveOperationException|RuntimeException e){System.err.println("Preferences are not cached: "+e);return false;}
    }
}
