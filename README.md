

# Redhat Uplift Rhel 7 to 8  

## News :
Added new role :  rhel-ctm 
Tasks: Checking and updating service/config, enabling and starting the service.
- The role is triggered in the play just after rhel-puppet role.
- It can be triggered alone as all the roles we have
eg: ansible-playbook -i hosts uplift_RHEL8.yml --start-at-task rhel-ctm --tags rhel-ctm,execute


# Added tags and tasks with the same name of the role for running the Play from a specific role in case of failure 
### Let's say the playbook failed at rhel-versionlock task you can avoid running the whole playbook again by running the command as shown below

### eg:  ansible-playbook -i hosts uplift_RHEL8.yml --start-at-task rhel-versionlock --tags rhel-versionlock,execute 

Note : The task with the name of the role is actually doing a new "gather_facts"  in order to loadup the special variables needed by ansible.


## Playbooks & TAGS :  

### uplift_RHEL8.yml - Main Playbook

Usable tags :  
- enable_bssh_access  - Grants access to the servers via bssh  
- disable_bssh_access - Removes the access via bssh  
- puppet_override - Overrides if present the following Puppet params : vfgosshd_sshd_config_hostkey and vfgoidm_active  
- execute - Runs the in-place upgrade process  
- maintenance - Runs maintenace and updates the standard uplift root passwd.  
Important:
- every role has a task and tag whit it's name!  
eg:  
role : rhel-nfs has now : tag = rhel-nfs and task = rhel-nfs  
role : rhel-fs_migration has now : tag = rhel-fs_migration and task = rhel-fs_migration  




### discovery.yml - Pre-checks Playbook

Usable tags:  
- discovery - runs a precheck on the inventory hosts and saves a leapp assesment under /home/$LDAP_USER/hostname.log


## Contents:

### 1. [General Information](/docu/General_Information.md)
### 2. [Modules](/docu/Modules.md)
### 3. [Fixes, Updates and various changes](/docu/Implemented_Updates.md)
### 4. [Work In Progress](/docu/Work_in_progress.md)
### 5. [How to use it](/docu/Usage.md)
### 6. [In testing](docu/tests.md)
